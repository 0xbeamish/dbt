{{
    config(
        materialized="incremental",
        snowflake_warehouse="SYNAPSE",
        database="RESULTS",
        schema="EZ_METRICS",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    bridge_volume_metrics as (
        select date, bridge_volume
        from {{ ref("fact_synapse_bridge_volume") }}
        where chain is null
    ),
    bridge_flows_metrics as (
        select date, SUM(inflow) as inflow, SUM(outflow) as outflow
        from {{ ref("fact_synapse_bridge_volume") }}
        where chain is not null
        group by 1
    ),
    bridge_daa_metrics as (
        select date, bridge_daa
        from {{ ref("fact_synapse_bridge_daa") }}
    ),
    tvl_metrics as (
        select date, sum(balance_usd) as tvl
        from {{ ref("fact_synapse_arbitrum_tvl") }}
        group by 1
    )
    , market_metrics as ({{ get_coingecko_metrics("synapse-2") }})
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'bridge_volume_metrics',
                'bridge_flows_metrics',
                'bridge_daa_metrics',
                'market_metrics'
            ]
        ) }}
    )

select
    date_spine.date as date
    , 'synapse' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume as token_volume

    -- Usage Data
    , bridge_daa_metrics.bridge_daa as bridge_dau
    , bridge_volume_metrics.bridge_volume as bridge_volume
    , bridge_flows_metrics.inflow
    , bridge_flows_metrics.outflow
    , tvl_metrics.tvl

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join bridge_volume_metrics using (date)
left join bridge_daa_metrics using (date)
left join market_metrics using (date)
left join bridge_flows_metrics using (date)
left join tvl_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
