{{
    config(
        materialized="incremental",
        snowflake_warehouse="ARBITRUM_TVL_WH",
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
    tvl_metrics as (
        select date, sum(balance_usd) as tvl
        from {{ ref("fact_abracadabra_arbitrum_tvl") }}
        group by 1
    )
    , market_metrics as ({{ get_coingecko_metrics("spell-token") }})
select
    coalesce(tvl_metrics.date, market_metrics.date) as date
    , 'abracadabra' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume as token_volume

    -- Usage Data
    , tvl_metrics.tvl

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from tvl_metrics
full outer join market_metrics using (date)
where true
{{ ez_metrics_incremental('coalesce(tvl_metrics.date, market_metrics.date)', backfill_date) }}
and coalesce(tvl_metrics.date, market_metrics.date) < to_date(sysdate())
