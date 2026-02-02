{{
    config(
        materialized="incremental",
        unique_key=["date", "pool"],
        incremental_strategy="delete+insert",
        on_schema_change="append_new_columns",
        snowflake_warehouse="QUICKSWAP"
    )
}}

{% set lookback_days = 7 %}

-- Schema migration guard: Fail early if incremental but new columns don't exist
{% if is_incremental() %}
    {% set columns = adapter.get_columns_in_relation(this) %}
    {% set column_names = columns | map(attribute='name') | map('lower') | list %}
    {% if 'token0_amount_native' not in column_names %}
        {{ exceptions.raise_compiler_error('Schema migration required: token0_amount_native column missing. Run with --full-refresh') }}
    {% endif %}
{% endif %}

-- Filter out known spam/inflated TVL pools
-- LGNS/DAI pool (0x882df4b0fb50a229c3b4124eb18c759911485bfb) excluded due to suspected wash trading

{% if not is_incremental() %}
-- FULL REFRESH: Use recursive CTE for date spine
with recursive
    pools as (
        select
            decoded_log:"pair"::string as pool,
            decoded_log:"token0"::string as token0,
            decoded_log:"token1"::string as token1
        from {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }}
        where
            lower(contract_address) = lower('0x5757371414417b8C6CAad45bAeF941aBc7d3Ab32')
            and event_name = 'PairCreated'
    ),
    all_pool_events as (
        select
            t1.event_name,
            t2.*,
            t1.tx_hash,
            t1.block_number,
            t1.decoded_log,
            t1.block_timestamp
        from {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }} t1
        inner join pools t2 on lower(t1.contract_address) = lower(t2.pool)
        where t1.event_name in ('Mint', 'Burn', 'Swap')
    ),
    mint_and_burn_and_swap_liquidity as (
        select
            trunc(block_timestamp, 'day') as date,
            tx_hash,
            event_name,
            pool,
            token0,
            case
                when event_name = 'Burn'
                then - decoded_log:"amount0"::float
                when event_name = 'Swap'
                then decoded_log:"amount0In"::float - decoded_log:"amount0Out"::float
                else decoded_log:"amount0"::float
            end as token0_amount,
            token1,
            case
                when event_name = 'Burn'
                then - decoded_log:"amount1"::float
                when event_name = 'Swap'
                then decoded_log:"amount1In"::float - decoded_log:"amount1Out"::float
                else decoded_log:"amount1"::float
            end as token1_amount
        from all_pool_events
    ),
    adjusted_mint_and_burn_and_swap_liquidity as (
        select
            t1.date,
            t1.tx_hash,
            t1.event_name,
            t1.pool,
            t1.token0,
            t1.token0_amount,
            t2.decimals as token0_decimals,
            t1.token0_amount / pow(10, token0_decimals) as token0_amount_adj,
            t1.token1,
            t1.token1_amount,
            t3.decimals as token1_decimals,
            t1.token1_amount / pow(10, token1_decimals) as token1_amount_adj
        from mint_and_burn_and_swap_liquidity t1
        left join {{ source('POLYGON_FLIPSIDE', 'dim_contracts') }} t2
            on lower(t1.token0) = lower(t2.address)
        left join {{ source('POLYGON_FLIPSIDE', 'dim_contracts') }} t3
            on lower(t1.token1) = lower(t3.address)
        where token0_decimals != 0 and token1_decimals != 0
    ),
    token_changes_per_pool_per_day as (
        select
            date,
            pool,
            token0,
            sum(token0_amount_adj) as token0_amount_per_day,
            token1,
            sum(token1_amount_adj) as token1_amount_per_day
        from adjusted_mint_and_burn_and_swap_liquidity
        group by date, pool, token0, token1
    ),
    min_date as (
        select min(date) as date, pool, token0, token1
        from token_changes_per_pool_per_day
        group by pool, token0, token1
    ),
    date_range as (
        select
            date,
            pool,
            token0,
            0::float as token0_amount_per_day,
            token1,
            0::float as token1_amount_per_day
        from min_date
        union all
        select
            dateadd(day, 1, date),
            pool,
            token0,
            token0_amount_per_day,
            token1,
            token1_amount_per_day
        from date_range
        where date < to_date(sysdate())
    ),
    token_changes_per_pool_per_day_every_day as (
        select * from date_range
        union all
        select * from token_changes_per_pool_per_day
    ),
    token_cumulative_per_day_raw as (
        select
            date,
            pool,
            token0,
            sum(token0_amount_per_day) over (partition by pool order by date) as token0_cumulative,
            token1,
            sum(token1_amount_per_day) over (partition by pool order by date) as token1_cumulative
        from token_changes_per_pool_per_day_every_day
    ),
    token_cumulative_per_day as (
        select *
        from token_cumulative_per_day_raw
        group by date, pool, token0, token0_cumulative, token1, token1_cumulative
    ),
    average_token_price_per_day as (
        select trunc(hour, 'day') as date, token_address, symbol, avg(price) as price
        from {{ source('POLYGON_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
        group by date, token_address, symbol
    ),
    with_price as (
        select
            t1.date,
            pool,
            token0,
            t2.symbol as token0_symbol,
            coalesce(t2.price, 0) as token0_price,
            token0_cumulative,
            token0_cumulative * token0_price as token0_amount_usd,
            token1,
            t3.symbol as token1_symbol,
            coalesce(t3.price, 0) as token1_price,
            token1_cumulative,
            token1_cumulative * token1_price as token1_amount_usd
        from token_cumulative_per_day t1
        left join average_token_price_per_day t2
            on t1.date = t2.date and lower(t1.token0) = lower(t2.token_address)
        left join average_token_price_per_day t3
            on t1.date = t3.date and lower(t1.token1) = lower(t3.token_address)
    ),
    viable_pools as (
        select
            date,
            pool,
            token0,
            token0_symbol,
            token0_cumulative as token0_amount_native,
            token0_amount_usd,
            token1,
            token1_symbol,
            token1_cumulative as token1_amount_native,
            token1_amount_usd,
            token0_amount_usd + token1_amount_usd as tvl
        from with_price
        where abs(
            ln(abs(coalesce(nullif(token0_amount_usd, 0), 1))) / ln(10)
            - ln(abs(coalesce(nullif(token1_amount_usd, 0), 1))) / ln(10)
        ) < 2
    )
select
    date,
    'polygon' as chain,
    'quickswap' as app,
    'v2' as version,
    'DeFi' as category,
    pool,
    token0 as token_0,
    token0_symbol as token_0_symbol,
    token0_amount_native,
    token1 as token_1,
    token1_symbol as token_1_symbol,
    token1_amount_native,
    sum(tvl) as tvl
from viable_pools
where date is not null
    and lower(pool) not in ('0x882df4b0fb50a229c3b4124eb18c759911485bfb')  -- LGNS/DAI spam pool
group by date, pool, token0, token0_symbol, token0_amount_native, token1, token1_symbol, token1_amount_native

{% else %}
-- INCREMENTAL: Only process recent data, union with existing
with pools as (
    select
        decoded_log:"pair"::string as pool,
        decoded_log:"token0"::string as token0,
        decoded_log:"token1"::string as token1
    from {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }}
    where
        lower(contract_address) = lower('0x5757371414417b8C6CAad45bAeF941aBc7d3Ab32')
        and event_name = 'PairCreated'
),

-- Get existing data before lookback window
-- NOTE: After schema change adding native amount columns, requires --full-refresh
existing_data as (
    select
        date, chain, app, version, category, pool,
        token_0, token_0_symbol, token0_amount_native,
        token_1, token_1_symbol, token1_amount_native, tvl
    from {{ this }}
    where date < (select max(date) - interval '{{ lookback_days }} days' from {{ this }})
),

-- Get recent events
all_pool_events as (
    select
        t1.event_name,
        t2.*,
        t1.tx_hash,
        t1.block_number,
        t1.decoded_log,
        t1.block_timestamp
    from {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }} t1
    inner join pools t2 on lower(t1.contract_address) = lower(t2.pool)
    where t1.event_name in ('Mint', 'Burn', 'Swap')
        and t1.block_timestamp >= (select max(date) - interval '{{ lookback_days }} days' from {{ this }})
),

mint_and_burn_and_swap_liquidity as (
    select
        trunc(block_timestamp, 'day') as date,
        tx_hash,
        event_name,
        pool,
        token0,
        case
            when event_name = 'Burn' then - decoded_log:"amount0"::float
            when event_name = 'Swap' then decoded_log:"amount0In"::float - decoded_log:"amount0Out"::float
            else decoded_log:"amount0"::float
        end as token0_amount,
        token1,
        case
            when event_name = 'Burn' then - decoded_log:"amount1"::float
            when event_name = 'Swap' then decoded_log:"amount1In"::float - decoded_log:"amount1Out"::float
            else decoded_log:"amount1"::float
        end as token1_amount
    from all_pool_events
),

adjusted_mint_and_burn_and_swap_liquidity as (
    select
        t1.date, t1.tx_hash, t1.event_name, t1.pool,
        t1.token0, t1.token0_amount, t2.decimals as token0_decimals,
        t1.token0_amount / pow(10, t2.decimals) as token0_amount_adj,
        t1.token1, t1.token1_amount, t3.decimals as token1_decimals,
        t1.token1_amount / pow(10, t3.decimals) as token1_amount_adj
    from mint_and_burn_and_swap_liquidity t1
    left join {{ source('POLYGON_FLIPSIDE', 'dim_contracts') }} t2 on lower(t1.token0) = lower(t2.address)
    left join {{ source('POLYGON_FLIPSIDE', 'dim_contracts') }} t3 on lower(t1.token1) = lower(t3.address)
    where t2.decimals != 0 and t3.decimals != 0
),

token_changes_per_pool_per_day as (
    select date, pool, token0, sum(token0_amount_adj) as token0_amount_per_day,
           token1, sum(token1_amount_adj) as token1_amount_per_day
    from adjusted_mint_and_burn_and_swap_liquidity
    group by date, pool, token0, token1
),

-- Get historical cumulative from existing table at lookback boundary (reuses stored values, no rescan)
historical_cumulative as (
    select
        pool,
        token_0 as token0,
        token_1 as token1,
        token0_amount_native as token0_cumulative_start,
        token1_amount_native as token1_cumulative_start
    from {{ this }}
    where date = (select max(date) - interval '{{ lookback_days }} days' from {{ this }})
),

-- Generate date spine for lookback window
date_spine as (
    select dateadd(day, seq4(), (select max(date) - interval '{{ lookback_days }} days' from {{ this }})) as date
    from table(generator(rowcount => {{ lookback_days + 2 }}))
    where date <= current_date()
),

-- Calculate cumulative for lookback window
token_cumulative_per_day as (
    select
        ds.date, tc.pool, tc.token0, tc.token1,
        coalesce(hc.token0_cumulative_start, 0) + sum(coalesce(tc2.token0_amount_per_day, 0)) over (partition by tc.pool order by ds.date) as token0_cumulative,
        coalesce(hc.token1_cumulative_start, 0) + sum(coalesce(tc2.token1_amount_per_day, 0)) over (partition by tc.pool order by ds.date) as token1_cumulative
    from (select distinct pool, token0, token1 from token_changes_per_pool_per_day) tc
    cross join date_spine ds
    left join token_changes_per_pool_per_day tc2 on tc.pool = tc2.pool and ds.date = tc2.date
    left join historical_cumulative hc on tc.pool = hc.pool
),

average_token_price_per_day as (
    select trunc(hour, 'day') as date, token_address, symbol, avg(price) as price
    from {{ source('POLYGON_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    where hour >= (select max(date) - interval '{{ lookback_days }} days' from {{ this }})
    group by date, token_address, symbol
),

with_price as (
    select
        t1.date, t1.pool, t1.token0, t2.symbol as token0_symbol,
        coalesce(t2.price, 0) as token0_price, t1.token0_cumulative,
        t1.token0_cumulative * coalesce(t2.price, 0) as token0_amount_usd,
        t1.token1, t3.symbol as token1_symbol,
        coalesce(t3.price, 0) as token1_price, t1.token1_cumulative,
        t1.token1_cumulative * coalesce(t3.price, 0) as token1_amount_usd
    from token_cumulative_per_day t1
    left join average_token_price_per_day t2 on t1.date = t2.date and lower(t1.token0) = lower(t2.token_address)
    left join average_token_price_per_day t3 on t1.date = t3.date and lower(t1.token1) = lower(t3.token_address)
),

viable_pools as (
    select date, pool, token0, token0_symbol, token0_cumulative as token0_amount_native, token0_amount_usd,
           token1, token1_symbol, token1_cumulative as token1_amount_native, token1_amount_usd,
           token0_amount_usd + token1_amount_usd as tvl
    from with_price
    where abs(ln(abs(coalesce(nullif(token0_amount_usd, 0), 1))) / ln(10)
            - ln(abs(coalesce(nullif(token1_amount_usd, 0), 1))) / ln(10)) < 2
),

new_data as (
    select
        date, 'polygon' as chain, 'quickswap' as app, 'v2' as version, 'DeFi' as category,
        pool, token0 as token_0, token0_symbol as token_0_symbol, token0_amount_native,
        token1 as token_1, token1_symbol as token_1_symbol, token1_amount_native, sum(tvl) as tvl
    from viable_pools
    where date is not null and lower(pool) not in ('0x882df4b0fb50a229c3b4124eb18c759911485bfb')
    group by date, pool, token0, token0_symbol, token0_amount_native, token1, token1_symbol, token1_amount_native
)

select * from existing_data
union all
select * from new_data
{% endif %}
