{{
    config(
        materialized="table",
        snowflake_warehouse="STARKNET",
    )
}}

with supply_data as (
    select
        date(date) as date
        , community_provisions
        , community_rebates
        , starkware
        , donations
        , grants_dps
        , foundation_strategic_reserves
        , foundation_treasury
        , early_contributors
        , investors
        , total_unlocked
        , total_locked
    from {{ source('MANUAL_STATIC_TABLES', 'starknet_daily_supply_data') }}
)

, date_spine as (
    select
        date
    from {{ ref('dim_date_spine') }}
    where date between 
        (select min(date) from supply_data)
        and 
        (select max(date) from supply_data)
)

, joined_data as (
    select
        ds.date
        , sd.community_provisions
        , sd.community_rebates
        , sd.starkware
        , sd.donations
        , sd.grants_dps
        , sd.foundation_strategic_reserves
        , sd.foundation_treasury
        , sd.early_contributors
        , sd.investors
        , sd.total_unlocked
        , sd.total_locked
    from date_spine ds
    left join supply_data sd using (date)
)

, forward_filled_supply_data as (
    select
        date
        , last_value(coalesce(community_provisions, 0) ignore nulls) over (order by date rows between unbounded preceding and current row) as community_provisions
        , last_value(coalesce(community_rebates, 0) ignore nulls) over (order by date rows between unbounded preceding and current row) as community_rebates
        , last_value(coalesce(starkware, 0) ignore nulls) over (order by date rows between unbounded preceding and current row) as starkware
        , last_value(coalesce(donations, 0) ignore nulls) over (order by date rows between unbounded preceding and current row) as donations
        , last_value(coalesce(grants_dps, 0) ignore nulls) over (order by date rows between unbounded preceding and current row) as grants_dps
        , last_value(coalesce(foundation_strategic_reserves, 0) ignore nulls) over (order by date rows between unbounded preceding and current row) as foundation_strategic_reserves
        , last_value(coalesce(foundation_treasury, 0) ignore nulls) over (order by date rows between unbounded preceding and current row) as foundation_treasury
        , last_value(coalesce(early_contributors, 0) ignore nulls) over (order by date rows between unbounded preceding and current row) as early_contributors
        , last_value(coalesce(investors, 0) ignore nulls) over (order by date rows between unbounded preceding and current row) as investors
        , last_value(total_unlocked ignore nulls) over (order by date rows between unbounded preceding and current row) as total_unlocked
        , last_value(total_locked ignore nulls) over (order by date rows between unbounded preceding and current row) as total_locked
    from joined_data
)
, cumulative_buckets as (
    select
        date
        , sum(community_provisions) over (order by date rows between unbounded preceding and current row) as community_provisions_cumulative
        , sum(community_rebates) over (order by date rows between unbounded preceding and current row) as community_rebates_cumulative
        , sum(starkware) over (order by date rows between unbounded preceding and current row) as starkware_cumulative
        , sum(donations) over (order by date rows between unbounded preceding and current row) as donations_cumulative
        , sum(grants_dps) over (order by date rows between unbounded preceding and current row) as grants_dps_cumulative
        , sum(foundation_strategic_reserves) over (order by date rows between unbounded preceding and current row) as foundation_strategic_reserves_cumulative
        , sum(foundation_treasury) over (order by date rows between unbounded preceding and current row) as foundation_treasury_cumulative
        , sum(early_contributors) over (order by date rows between unbounded preceding and current row) as early_contributors_cumulative
        , sum(investors) over (order by date rows between unbounded preceding and current row) as investors_cumulative
        , total_unlocked
        , total_locked
    from forward_filled_supply_data
)

, first_principles_supply as (
    select
        date
        , 10000000000 as max_supply_native
        , 10000000000 as total_supply_native
        , (coalesce(community_rebates_cumulative, 0)
            + coalesce(starkware_cumulative, 0)
            + coalesce(donations_cumulative, 0)
            + coalesce(grants_dps_cumulative, 0)
            + coalesce(foundation_strategic_reserves_cumulative, 0)
            + coalesce(foundation_treasury_cumulative, 0)
          ) as total_protocol_holdings
        , total_unlocked - total_protocol_holdings as outstanding_supply_native
        , outstanding_supply_native as circulating_supply_native
        , total_unlocked
        , total_locked
    from cumulative_buckets
)

select
    date
    , max_supply_native
    , total_supply_native
    , outstanding_supply_native
    , circulating_supply_native
from first_principles_supply