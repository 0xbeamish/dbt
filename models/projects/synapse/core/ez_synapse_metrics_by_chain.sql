{{
    config(
        materialized="table",
        snowflake_warehouse="SYNAPSE",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    bridge_volume_metrics as (
        select date, chain, inflow, outflow
        from {{ ref("fact_synapse_bridge_volume") }}
        where chain is not null
    )
    , tvl_metrics as (
        select date, chain, sum(balance_usd) as tvl
        from {{ ref("fact_synapse_arbitrum_tvl") }}
        group by 1, 2
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
            'bridge_volume_metrics',
            'tvl_metrics'
        ], column_name='chain') }}
    )
select
    date_spine.date
    , 'synapse' as artemis_id
    , 'arbitrum' as chain

    -- Standardized Metrics

    -- Usage Data
    , bridge_volume_metrics.inflow as inflow
    , bridge_volume_metrics.outflow as outflow
    , tvl_metrics.tvl

from date_spine
left join bridge_volume_metrics using (date, chain)
left join tvl_metrics using (date, chain)
