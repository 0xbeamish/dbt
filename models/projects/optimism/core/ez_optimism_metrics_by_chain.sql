{{
    config(
        materialized="table",
        snowflake_warehouse="OPTIMISM",
        database="optimism",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ai_agent_enabled", "production"]
    )
}}

with
    bridge_volume_metrics as (
        select date, chain, inflow, outflow
        from {{ ref("fact_optimism_bridge_bridge_volume") }}
        
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
            'bridge_volume_metrics'
        ], column_name='chain') }}
    )
select
    date_spine.date,
    'optimism' as artemis_id,
    date_spine.chain,

    --Bride Data
    bridge_volume_metrics.inflow,
    bridge_volume_metrics.outflow
from date_spine
left join bridge_volume_metrics using (date, chain)
