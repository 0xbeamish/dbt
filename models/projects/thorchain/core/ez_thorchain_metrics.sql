{{
    config(
        materialized='incremental',
        snowflake_warehouse='THORCHAIN',
        database='THORCHAIN',
        schema='core',
        alias='ez_metrics',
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

with thorchain_tvl as (
    {{ get_defillama_protocol_tvl('thorchain') }}
)
, market_metrics as (
    {{ get_coingecko_metrics('thorchain') }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'thorchain_tvl',
            'market_metrics'
        ]
    ) }}
)

select
    date_spine.date
    , 'thorchain' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price as price
    , market_metrics.token_volume as token_volume
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc

    -- Usage Data
    , thorchain_tvl.tvl as tvl

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join thorchain_tvl using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
and thorchain_tvl.name = 'thorchain' -- macro above returns data for 'Thorchain Lending' too, so we filter by name