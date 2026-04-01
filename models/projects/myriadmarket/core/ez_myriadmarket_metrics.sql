{{
    config(
        materialized="incremental",
        snowflake_warehouse="MYRIADMARKET",
        database="myriadmarket",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH metrics AS (
    SELECT
        date,
        volume,
        open_interest,
        transactions,
        fees,
        dau
    FROM {{ ref('fact_myriadmarket_metrics') }}
),
date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE date < to_date(sysdate())
      AND date >= (SELECT MIN(date) FROM {{ ref('fact_myriadmarket_metrics') }})
)
SELECT
    date_spine.date,
    'myriadmarket' as artemis_id,

    -- Standardized Metrics
    m.dau as spot_dau,
    m.volume as spot_volume,
    m.transactions as spot_txns,
    m.fees as spot_fees,
    m.open_interest,

    -- Bespoke Metrics
    m.open_interest / NULLIF(m.volume, 0) as oi_by_volume_ratio,

    -- timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
FROM date_spine
LEFT JOIN metrics m USING(date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())

