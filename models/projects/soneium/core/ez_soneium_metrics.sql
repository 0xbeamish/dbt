{{
    config(
        materialized="incremental",
        snowflake_warehouse="SONEIUM",
        database="soneium",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2024-12-02'
        AND date < to_date(sysdate())
    )
    , fundamental_metrics AS (SELECT * FROM {{ ref("fact_soneium_fundamental_metrics") }})

SELECT
    date_spine.date
    , 'soneium' AS artemis_id

    -- Standardized Metrics

    -- Usage Data
    , fundamental_metrics.daa as chain_dau
    , fundamental_metrics.daa as dau
    , fundamental_metrics.txns as chain_txns
    , fundamental_metrics.txns as txns

    -- Fee Data
    , fundamental_metrics.fees_native
    , fundamental_metrics.fees
    , fundamental_metrics.fees / fundamental_metrics.txns as chain_avg_txn_fee

    -- timestamp columns    
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN fundamental_metrics USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())
