{{
    config(
        materialized='table',
        snowflake_warehouse='PLUME',
        database='PLUME',
        schema='core',
        alias='ez_metrics_by_symbol',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
 }}

 with date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date between '2024-01-01' and (to_date(sysdate()) - 1)
)

, plume_stablecoin_supply_metrics as (
    select
        date
        , symbol
        , stablecoin_supply_usd
        , null as rwa_tvl
    from {{ ref('fact_plume_stablecoin_supply_by_date_and_chain') }}
)
, plume_rwa_supply_metrics as (
    select
        date
        , symbol
        , null as stablecoin_supply_usd
        , rwa_supply_usd as rwa_tvl
    from {{ ref('fact_plume_rwa_supply_by_date_and_chain') }}
)


select
    ds.date,
    p.symbol,
    p.stablecoin_supply_usd  as stablecoin_total_supply,
    p.rwa_tvl as rwa_tvl
from date_spine ds
left join plume_stablecoin_supply_metrics p using(date)

union all

select
    ds.date,
    p.symbol,
    p.stablecoin_supply_usd as stablecoin_total_supply,
    p.rwa_tvl as rwa_tvl
from date_spine ds
left join plume_rwa_supply_metrics p using(date)

order by date desc