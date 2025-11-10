{{
    config(
        materialized="table",
        snowflake_warehouse="TEZOS",
    )
}}

with tezos_statistics as (
    select
        date(date) as date
        , total_supply as total_supply_native
        , circulating_supply as circulating_supply_native
        , total_burned as burns_native
    from {{ source("raw_tezos_daily_statistics", "raw_tezos_daily_statistics") }}
)
, constants as (
    select
        date
        , total_supply_native as max_supply_native
        , circulating_supply_native as circulating_supply_native
        , total_supply_native * 0.7959 as ico_allocation              -- 79.59% - unlocked at genesis
        , total_supply_native * 0.0041 as early_supporters_allocation -- 0.41% - unlocked at genesis
        , total_supply_native * 0.10   as dls_allocation              -- 10% - 4 year vesting
        , total_supply_native * 0.10   as foundation_allocation       -- 10% - 4 year vesting
        , 48 as vesting_months                                         -- 4 years = 48 months
    from tezos_statistics
    where date = '2018-06-30'
)
, date_spine as (
    select
        date
    from {{ ref("dim_date_spine") }}
    where date between (select min(date) from tezos_statistics) and sysdate()
)
, vesting_schedule as (
    select
        d.date
        , c.max_supply_native
        , c.circulating_supply_native
        , c.ico_allocation
        , c.early_supporters_allocation
        , c.dls_allocation
        , c.foundation_allocation
        , case
            when datediff(month, c.date, d.date) >= c.vesting_months then c.dls_allocation
            when datediff(month, c.date, d.date) < 0 then 0
            else c.dls_allocation * (datediff(month, c.date, d.date) / c.vesting_months)
        end as dls_vested
        , case
            when datediff(month, c.date, d.date) >= c.vesting_months then c.foundation_allocation
            when datediff(month, c.date, d.date) < 0 then 0
            else c.foundation_allocation * (datediff(month, c.date, d.date) / c.vesting_months)
        end as foundation_vested
    from date_spine d
    cross join constants c
)
, combined_data as (
    select
        vs.date
        , vs.max_supply_native
        , vs.circulating_supply_native
        , vs.ico_allocation
        , vs.early_supporters_allocation
        , vs.dls_allocation
        , vs.foundation_allocation
        , vs.dls_vested
        , vs.foundation_vested
    from vesting_schedule vs
)
, final_supply as (
    select
        date
        , max_supply_native
        , max_supply_native as total_supply_native
        , total_supply_native - (foundation_vested + dls_vested) as outstanding_supply_native
        , circulating_supply_native
    from combined_data
)
select
    date
    , max_supply_native
    , total_supply_native
    , outstanding_supply_native
    , circulating_supply_native
from final_supply
order by date desc