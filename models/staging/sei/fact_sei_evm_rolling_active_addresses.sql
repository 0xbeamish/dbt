{{
    config(
        materialized="incremental",
        unique_key=["date"],
        snowflake_warehouse="SEI_LG",
    )
}}

with distinct_dates as (
    select
        convert_timezone('UTC', block_time)::date as raw_date
    from {{ source("sei_dune", "transactions") }}
)
, distinct_dates_for_rolling_active_addresses as (
    select
        convert_timezone('UTC', block_time)::date as raw_date
        , from_hex as from_address
    from {{ source("sei_dune", "transactions") }}
    where from_address is not null
)
, rolling_mau as (
    select
        t1.raw_date
        , coalesce(count(distinct t2.from_address), 0) as mau
    from distinct_dates t1
    join distinct_dates_for_rolling_active_addresses t2 on t2.raw_date between dateadd(DAY, -29, t1.raw_date) and t1.raw_date
        group by t1.raw_date
)
, rolling_wau as (
        select 
            t1.raw_date,
            coalesce(count(distinct t2.from_address), 0) as wau
        from distinct_dates t1
        join distinct_dates_for_rolling_active_addresses t2 on t2.raw_date between dateadd(DAY, -6, t1.raw_date) and t1.raw_date
        group by t1.raw_date
)
select 
    rolling_mau.raw_date as date,
    'sei_evm' as chain,
    mau,
    wau
from rolling_mau
left join rolling_wau using(raw_date)
where rolling_mau.raw_date < to_date(sysdate())
order by date
