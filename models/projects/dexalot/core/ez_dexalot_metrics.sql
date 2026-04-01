{{
    config(
        materialized="incremental",
        snowflake_warehouse="DEXALOT",
        database="DEXALOT",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2025-05-27' AND date < to_date(sysdate())
    )
    , fundamental_data AS (
        SELECT
            date, chain, dau, txns, fees_native
        FROM {{ ref("fact_dexalot_fundamental_metrics") }}
    )
    , market_data AS ({{ get_coingecko_metrics("dexalot") }})

SELECT
    date_spine.date
    , 'dexalot' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , fundamental_data.dau AS chain_dau
    , fundamental_data.dau
    , fundamental_data.txns AS chain_txns
    , fundamental_data.txns

    -- Fee Data
    , fundamental_data.fees_native
    , fundamental_data.fees_native * market_data.price AS fees
    , fundamental_data.fees_native * market_data.price as chain_fees
    , (fundamental_data.fees_native * market_data.price) / fundamental_data.txns as chain_avg_txn_fee

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine 
LEFT JOIN fundamental_data USING (date)
LEFT JOIN market_data USING (date)
WHERE true 
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())
