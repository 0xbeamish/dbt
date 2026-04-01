{{
    config(
        materialized="incremental",
        snowflake_warehouse="OPINION",
        database="opinion",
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
        dau,
        spot_volume,
        spot_txns,
        spot_fees
     FROM {{ ref("fact_opinion_metrics") }}
), 
open_interest as (
    SELECT
        date,
        open_interest
    FROM {{ ref("fact_opinion_open_interest") }}
),

date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2025-10-22' AND date < to_date(sysdate())
)


SELECT 
    date_spine.date
    , 'opinion' as artemis_id

    -- Standardized Metrics
    , metrics.dau as spot_dau
    , metrics.spot_volume as spot_volume
    , metrics.spot_txns as spot_txns
    , metrics.spot_fees as spot_fees
    , open_interest.open_interest

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join metrics using (date)
left join open_interest using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
and date_spine.date < to_date(sysdate())