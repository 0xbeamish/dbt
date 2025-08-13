{{
    config(
        materialized="table",
        snowflake_warehouse="LAYERZERO"
    )
}}

with manual_vesting as (
    select
        date
        , premine_unlocks
    from {{ source('MANUAL_STATIC_TABLES', 'layerzero_daily_premine_unlocks') }}
)
, date_spine as (
    select *
    from {{ ref('dim_date_spine') }}
    where date between (select min(date) from manual_vesting)
                    and to_date(sysdate())
)
, supply_with_gaps as (
    select
        ds.date
        , 0 as emissions_native
        , coalesce(premine_unlocks, 0) as premine_unlocks_native
        , 0 as burns_native
    from date_spine ds
    left join manual_vesting using (date)
)
, cumulative as (
    select
        date
        , sum(emissions_native) over (order by date) as cum_emissions_native
        , sum(premine_unlocks_native) over (order by date) as cum_premine_unlocks_native
        , sum(burns_native) over (order by date) as cum_burns_native
    from supply_with_gaps
)
, circulating_point as (
    select
        date
        , (cum_emissions_native + cum_premine_unlocks_native - cum_burns_native) as circulating_supply_native_raw
    from cumulative
)
, forward_filled as (
    select
        date
        , last_value(circulating_supply_native_raw ignore nulls)
            over (order by date rows between unbounded preceding and current row) as circulating_supply_native
    from circulating_point
)
select
    date
    , emissions_native
    , premine_unlocks_native
    , burns_native
    , circulating_supply_native
from forward_filled
left join supply_with_gaps using (date)
order by date desc
