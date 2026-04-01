{{
    config(
        materialized="table",
        snowflake_warehouse="POLYGON",
        database="polygon",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    bridge_volume_metrics as (
        select date, chain, inflow, outflow
        from {{ ref("fact_polygon_pos_bridge_bridge_volume") }}
        
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
            'bridge_volume_metrics'
        ], column_name='chain') }}
    )
select
    date_spine.date,
    'polygon' as app,
    'Bridge' as category,
    date_spine.chain,
    bridge_volume_metrics.inflow,
    bridge_volume_metrics.outflow
from date_spine
left join bridge_volume_metrics using (date, chain)
