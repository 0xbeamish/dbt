{{
    config(
        materialized="incremental",
        snowflake_warehouse="BLACKHOLE",
        database="BLACKHOLE",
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
        WHERE date_spine.date >= (SELECT MIN(date) FROM {{ ref('fact_blackhole_metrics') }})
            AND date_spine.date < TO_DATE(SYSDATE())
    )
    , aggregated AS (
        SELECT
            date
            , SUM(volume) AS volume
            , SUM(transactions) AS transactions
            , SUM(dau) AS dau
            , SUM(tvl) AS tvl
            , SUM(fees) AS fees
        FROM {{ ref('fact_blackhole_metrics') }}
        GROUP BY 1
    )

SELECT
    date_spine.date
    , 'blackhole' as artemis_id
    , aggregated.volume AS spot_volume
    , aggregated.transactions AS spot_txns
    , aggregated.dau AS spot_dau
    , aggregated.tvl AS tvl
    , aggregated.fees AS spot_fees
    
    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN aggregated
    ON date_spine.date = aggregated.date
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())

