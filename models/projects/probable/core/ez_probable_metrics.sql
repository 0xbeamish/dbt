{{
    config(
        materialized="incremental",
        snowflake_warehouse="PROBABLE",
        database="probable",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH metrics as (
    SELECT
        date,
        spot_dau,
        spot_volume,
        spot_txns,
        open_interest
     FROM {{ ref("fact_probable_metrics") }}
),

date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= (SELECT MIN(date) FROM metrics)
    AND date < to_date(sysdate())
)

SELECT
    date_spine.date
    , 'probable' as artemis_id

    -- Standardized Metrics
    , metrics.spot_dau
    , metrics.spot_volume
    , metrics.spot_txns
    , metrics.open_interest

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN metrics USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date, custom_healing_days=5) }}
