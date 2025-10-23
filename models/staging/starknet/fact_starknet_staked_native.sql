{{
    config(
        materialized="table",
        snowflake_warehouse="STARKNET",
    )
}}

with params as (
    select
        timestamp '2024-11-01' as start_ts,
        current_timestamp as end_ts
),

params_dates as (
    select date(start_ts) as start_dt, date(end_ts) as end_dt
    from params
),

staker_addresses as (
    select distinct keys[1]::string as staker_address
    from {{ source('starknet_dune', 'events') }}, params
    where
    (
        lower(keys[0]::string) = lower('03b6a16ebac4a58ecc46138572e7504c85945e683548d467ce638a4b177a09c1')
        or lower(keys[1]::string) = lower('03b6a16ebac4a58ecc46138572e7504c85945e683548d467ce638a4b177a09c1')
    )
    and from_address = to_binary('00ca1702e64c81d9a07b86bd2c540188d92a2c73cf5cc0e508d949015e7e84a7', 'hex')
    and block_time >= (select start_ts from params)
    and block_time < (select end_ts from params)
),

-- Get stake updates for those stakers
stake_updates as (
    select
        date(block_time) as dt
        , keys[1]::string as staker_address
        , block_time
        , block_number
        , event_index
        , cast(try_to_decimal(pc_dbt_db.prod.varbinary_to_uint256(to_binary(data[2]::string, 'hex'))) / 1e18 as decimal(38,18)) as self_stake
        , cast(try_to_decimal(pc_dbt_db.prod.varbinary_to_uint256(to_binary(data[3]::string, 'hex'))) / 1e18 as decimal(38,18)) as delegate_stake
    from {{ source('starknet_dune', 'events') }}, params
    where
    (
        lower(keys[0]::string) = lower('00f50c8912e3b0f3100f29764ee3f9d7bf03d10292b5f44832090fa7666b9ab9')
        or lower(keys[1]::string) = lower('00f50c8912e3b0f3100f29764ee3f9d7bf03d10292b5f44832090fa7666b9ab9')
    )
    and keys[1]::string in (select staker_address from staker_addresses)
    and block_time >= (select start_ts from params)
    and block_time < (select end_ts from params)
),

-- Get latest stake values per day per staker
latest_per_day AS (
    select dt, staker_address, self_stake, delegate_stake
    from (
        select
        dt, staker_address, self_stake, delegate_stake,
        row_number() over (
            PARTITION BY dt, staker_address
            order by
            block_time desc,
            block_number desc,
            event_index desc
        ) as rn
        from stake_updates
    )
    where rn = 1
),

-- expand to every day for every staker
grid as (
    select d.date as dt, s.staker_address
    from {{ ref('dim_date_spine') }} d
    cross join staker_addresses s
    where d.date between (select start_dt from params_dates) and (select end_dt from params_dates)
),

-- Forward-fill missing values
filled_per_staker as (
    select
        g.dt,
        g.staker_address,
        last_value(l.self_stake ignore nulls) over (
            partition by g.staker_address order by g.dt
            rows between unbounded preceding and current row
        ) as self_stake_ff,
        last_value(l.delegate_stake ignore nulls) over (
            partition by g.staker_address order by g.dt
            rows between unbounded preceding and current row
        ) as delegate_stake_ff
    from grid g
    left join latest_per_day l on l.dt = g.dt and l.staker_address = g.staker_address
),

daily_total as (
    select
        date(dt) as date
        , sum(coalesce(self_stake_ff, 0) + coalesce(delegate_stake_ff, 0)) as staked_native
    from filled_per_staker
    group by 1
)

select date, staked_native
from daily_total
order by date desc