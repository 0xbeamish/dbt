{{
    config(
        materialized="table",
        snowflake_warehouse="SYNAPSE",
        database="synapse",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

with
    bridge_volume_metrics as (
        select date, chain, inflow, outflow
        from {{ ref("fact_synapse_bridge_volume") }}
        
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
            'bridge_volume_metrics'
        ], column_name='chain') }}
    )
select
    date_spine.date
    , 'synapse' as artemis_id
    , date_spine.chain

    -- Standardized Metrics

    -- Usage Data
    , bridge_volume_metrics.inflow as inflow
    , bridge_volume_metrics.outflow as outflow
    
from date_spine
left join bridge_volume_metrics using (date, chain)
