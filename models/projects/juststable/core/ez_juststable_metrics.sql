{{
    config(
        materialized="incremental",
        snowflake_warehouse="JUSTSTABLE",
        database="juststable",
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

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2021-05-01' AND date < to_date(sysdate())
    )
    , juststable_tvl AS (
        SELECT
            date
            , SUM(balance) as tvl
        FROM {{ref("fact_juststable_tvl_by_address")}}
        WHERE balance > 0
        GROUP BY 1
    )

SELECT
    date_spine.date
    , 'juststable' AS artemis_id

    -- Standardized Metrics

    -- Usage Data
    , juststable_tvl.tvl AS tvl

    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN juststable_tvl USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())
