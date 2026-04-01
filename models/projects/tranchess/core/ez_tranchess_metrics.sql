{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date"],
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        on_schema_change="append_new_columns",
        full_refresh=var("full_refresh", false),
        snowflake_warehouse="X_SMALL",
        database="tranchess",
        schema="core",
        alias="ez_metrics",
        group="ez_metrics",
        tags=["ez_metrics", "lending", "ai_agent_enabled", "production"],
    )
}}

/*
    Tranchess Easy Metrics (Aggregated)

    Daily TVL metrics for Tranchess aggregated across all supported chains.

    Data Source: DefiLlama API via Modal pipeline
    Currently supported chains: Ethereum, BSC, Scroll

    For chain-specific breakdown, see ez_tranchess_metrics_by_chain
*/

{% set backfill_date = var("backfill_date", none) %}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2021-01-01' AND date < TO_DATE(SYSDATE())
    ),

    tvl_by_chain AS (
        SELECT
            date,
            SUM(tvl) AS tvl
        FROM {{ ref("fact_tranchess_tvl") }}
        GROUP BY date
    ),

    market_metrics AS (
        {{ get_coingecko_metrics('tranchess') }}
    )

SELECT
    date_spine.date,
    'tranchess' AS artemis_id,

    -- Market Data
    market_metrics.price,
    market_metrics.market_cap,
    market_metrics.fdmc,
    market_metrics.token_volume,

    -- TVL
    tvl_by_chain.tvl,

    SYSDATE() AS created_on,
    SYSDATE() AS modified_on
FROM date_spine
LEFT JOIN tvl_by_chain USING (date)
LEFT JOIN market_metrics USING (date)
WHERE TRUE
    {{ ez_metrics_incremental('date_spine.date', backfill_date) }}
    AND date_spine.date < TO_DATE(SYSDATE())
