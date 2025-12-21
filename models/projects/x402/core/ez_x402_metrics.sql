{{
    config(
        materialized="incremental",
        snowflake_warehouse="X402",
        database="X402",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key=["date"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date_spine.date
        FROM {{ ref('dim_date_spine') }} date_spine
        WHERE date_spine.date >= '2025-05-01' 
            AND date_spine.date < TO_DATE(SYSDATE())
    )
    , aggregated AS (
        SELECT
            date
            , COUNT(DISTINCT tx_hash) AS txns
            , SUM(amount_usd) AS volume
            , COUNT(DISTINCT CASE WHEN fraud_flag = 0 THEN tx_hash END) AS real_txns
            , COUNT(DISTINCT CASE WHEN fraud_flag = 1 THEN tx_hash END) AS gamed_txns
            , SUM(CASE WHEN fraud_flag = 0 THEN amount_usd ELSE 0 END) AS real_volume
            , SUM(CASE WHEN fraud_flag = 1 THEN amount_usd ELSE 0 END) AS gamed_volume
        FROM {{ ref('fact_x402_all_txns') }}
        GROUP BY 1
    )

SELECT
    date_spine.date
    , COALESCE(aggregated.txns, 0) AS txns
    , COALESCE(aggregated.volume, 0) AS volume
    , CASE WHEN COALESCE(aggregated.txns, 0) > 0 THEN COALESCE(aggregated.volume, 0) / aggregated.txns ELSE 0 END AS avg_txn_size
    , COALESCE(aggregated.real_txns, 0) AS real_txns
    , COALESCE(aggregated.gamed_txns, 0) AS gamed_txns
    , COALESCE(aggregated.real_volume, 0) AS real_volume
    , COALESCE(aggregated.gamed_volume, 0) AS gamed_volume
    , CASE WHEN COALESCE(aggregated.txns, 0) > 0 THEN COALESCE(aggregated.gamed_txns, 0)::FLOAT / aggregated.txns::FLOAT ELSE 0 END AS percent_gamed_txns
    , CASE WHEN COALESCE(aggregated.volume, 0) > 0 THEN COALESCE(aggregated.gamed_volume, 0)::FLOAT / aggregated.volume::FLOAT ELSE 0 END AS percent_gamed_volume
    
    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN aggregated
    ON date_spine.date = aggregated.date
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())
