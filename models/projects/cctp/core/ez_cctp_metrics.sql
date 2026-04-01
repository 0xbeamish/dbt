{{
    config(
        materialized="incremental",
        snowflake_warehouse="CCTP",
        database="cctp",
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
        WHERE date >= '2023-04-18'
        AND date < to_date(sysdate())
    )
    , bridge_volume AS (
        SELECT date, bridge_volume
        FROM {{ ref("fact_cctp_bridge_volume") }}
        WHERE chain IS NULL
    ), 
    bridge_flows AS (
        SELECT date
            , SUM(inflow) as inflow
            , SUM(outflow) as outflow
        FROM {{ ref("fact_cctp_bridge_volume") }}
        WHERE chain IS NOT NULL
        GROUP BY 1
    )
    , bridge_dau AS (
        SELECT date
            , bridge_dau
        FROM {{ ref("fact_cctp_bridge_dau") }}
    )

SELECT
    date_spine.date AS date
    , 'cctp' AS artemis_id

    -- Standardized Metrics

    -- Usage Data
    , bridge_dau.bridge_dau
    , bridge_dau.bridge_dau AS dau
    , bridge_volume.bridge_volume
    , bridge_flows.inflow
    , bridge_flows.outflow

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN bridge_volume USING (date)
LEFT JOIN bridge_flows USING (date)
LEFT JOIN bridge_dau USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())
