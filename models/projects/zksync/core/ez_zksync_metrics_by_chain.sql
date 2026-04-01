{{
    config(
        materialized="table",
        snowflake_warehouse="ZKSYNC",
        database="zksync",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    bridge_volume_metrics as (
        select date, chain, inflow, outflow
        from {{ ref("fact_zksync_era_bridge_bridge_volume") }}
        
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
            'bridge_volume_metrics'
        ], column_name='chain') }}
    )
select
    date_spine.date
    , 'zksync' as artemis_id
    , date_spine.chain

    -- Standardized Metrics

    -- Usage Data
    , bridge_volume_metrics.inflow
    , bridge_volume_metrics.outflow

from date_spine
left join bridge_volume_metrics using (date, chain)