{{
    config(
        materialized="table",
        snowflake_warehouse="RAINBOW_BRIDGE",
        database="rainbow_bridge",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    bridge_volume as (
        select date, chain, inflow, outflow
        from {{ ref("fact_rainbow_bridge_bridge_volume") }}
        
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
            'bridge_volume'
        ], column_name='chain') }}
    )
select
    date_spine.date,
    'rainbow_bridge' as app,
    'Bridge' as category,
    date_spine.chain,
    bridge_volume.inflow,
    bridge_volume.outflow
from date_spine
left join bridge_volume using (date, chain)
