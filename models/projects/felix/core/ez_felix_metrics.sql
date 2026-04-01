{{
    config(
        materialized="incremental",
        snowflake_warehouse="FELIX",
        database="FELIX",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key=["date"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date_spine.date
        FROM {{ ref('dim_date_spine') }} date_spine
        WHERE date_spine.date >= '2025-11-13'
            AND date_spine.date < TO_DATE(SYSDATE())
    )
    , aggregated AS (
        SELECT
            date
            , MAX(perp_dau) AS perp_dau
            , SUM(perp_txns) AS perp_txns
            , SUM(perp_fees) AS perp_fees
            , SUM(perp_volume) AS perp_volume
            , SUM(open_interest) AS open_interest
        FROM {{ ref('fact_felix_metrics') }}
        GROUP BY 1
    )
    , tvl_data AS (
        SELECT date, tvl
        FROM {{ ref('fact_felix_tvl') }}
    )

SELECT
    date_spine.date
    , 'felix' as artemis_id
    , aggregated.perp_dau AS perp_dau
    , aggregated.perp_txns AS perp_txns
    , aggregated.perp_fees AS perp_fees
    -- Market Deployers earn 50% of the trading fees
    , aggregated.perp_fees * 0.5 AS perp_revenue
    , aggregated.perp_fees * 0.5 AS revenue
    , aggregated.perp_volume AS perp_volume
    , aggregated.open_interest AS open_interest
    , tvl_data.tvl AS tvl

    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN aggregated
    ON date_spine.date = aggregated.date
LEFT JOIN tvl_data
    ON date_spine.date = tvl_data.date
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())

