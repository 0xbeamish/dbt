{{
    config(
        materialized="incremental",
        snowflake_warehouse="TULIP",
        database="tulip",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key=["date"],
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        on_schema_change="append_new_columns",
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH tvl_data AS (
    SELECT
        date,
        SUM(balance) as tvl
    FROM {{ ref('fact_tulip_tvl') }}
    GROUP BY date
)

SELECT
    date,
    'tulip' as artemis_id,
    tvl
FROM tvl_data
WHERE TRUE
{{ ez_metrics_incremental("tvl_data.date", backfill_date) }}
and date < TO_DATE(SYSDATE())
ORDER BY date
