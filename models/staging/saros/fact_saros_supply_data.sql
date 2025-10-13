{{ 
    config(
        materialized="table"
        , snowflake_warehouse="SAROS"
    ) 
}}

with latest_source_json as (
    select
        date
        , max_supply
        , ecosystem_growth
        , community_development
        , investors
        , community_airdrops
        , liquidity_provision
        , strategic_reserve
        , core_contributors
        , total_supply
    from {{ source("MANUAL_STATIC_TABLES", "daily_saros_supply") }}
)
, date_spine as (
    select
        date
    from {{ ref("dim_date_spine") }}
    where date between 
        (select min(date) from latest_source_json)
        and (select max(date) from latest_source_json)
)
, joined_data as (
    select
        ds.date
        , sd.max_supply
        , sd.total_supply
        , sd.ecosystem_growth
        , sd.community_development
        , sd.investors
        , sd.community_airdrops
        , sd.liquidity_provision
        , sd.strategic_reserve
        , sd.core_contributors
    from date_spine ds
    left join latest_source_json sd using (date)
)
, forward_filled_supply_data as (
    select
        date
        , last_value(max_supply ignore nulls) over (order by date rows between unbounded preceding and current row) as max_supply
        , last_value(total_supply ignore nulls) over (order by date rows between unbounded preceding and current row) as total_supply
        , last_value(ecosystem_growth ignore nulls) over (order by date rows between unbounded preceding and current row) as ecosystem_growth
        , last_value(community_development ignore nulls) over (order by date rows between unbounded preceding and current row) as community_development
        , last_value(investors ignore nulls) over (order by date rows between unbounded preceding and current row) as investors
        , last_value(community_airdrops ignore nulls) over (order by date rows between unbounded preceding and current row) as community_airdrops
        , last_value(liquidity_provision ignore nulls) over (order by date rows between unbounded preceding and current row) as liquidity_provision
        , last_value(strategic_reserve ignore nulls) over (order by date rows between unbounded preceding and current row) as strategic_reserve
        , last_value(core_contributors ignore nulls) over (order by date rows between unbounded preceding and current row) as core_contributors
    from joined_data
)
, final_supply_data as (
    select
        date
        , max_supply as max_supply_native
        , total_supply as total_supply_native
        , ecosystem_growth + strategic_reserve + community_development as total_protocol_holdings
        , total_supply - total_protocol_holdings as outstanding_supply_native
        , investors + core_contributors as locked_tokens
        , outstanding_supply_native - locked_tokens as circulating_supply_native
    from forward_filled_supply_data
)

select
    date
    , max_supply_native
    , total_supply_native
    , outstanding_supply_native
    , circulating_supply_native
from final_supply_data