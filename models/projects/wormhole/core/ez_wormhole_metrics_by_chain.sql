{{ config(
    materialized="table",
    snowflake_warehouse="WORMHOLE",
    database="WORMHOLE",
    schema="core",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    alias="ez_metrics_by_chain"
) }}

with
    bridge_volume as (
        select date, chain, inflow, outflow
        from {{ ref("fact_wormhole_bridge_volume_gold") }}
        
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
            'bridge_volume'
        ], column_name='chain') }}
    )
select
    date_spine.date
    , 'wormhole' as artemis_id
    , date_spine.chain

    -- Standardized Metrics

    -- Usage Data
    , bridge_volume.inflow
    , bridge_volume.outflow

from date_spine
left join bridge_volume using (date, chain)
