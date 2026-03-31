{{
    config(
        materialized="incremental",
        snowflake_warehouse="RWA",
        database="fireblocks",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
        group="ez_metrics",
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH xstocks_aum AS (
    SELECT
        date
        , SUM(aum) AS xstocks_tokenized_aum
    FROM {{ ref("fact_xstocks_cex_aum") }}
    WHERE label = 'Fireblocks'
    GROUP BY 1
)
, date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= (SELECT MIN(date) FROM xstocks_aum)
      AND date < TO_DATE(SYSDATE())
)
SELECT
    ds.date
    , 'fireblocks' AS artemis_id
    , xa.xstocks_tokenized_aum
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine ds
LEFT JOIN xstocks_aum xa ON ds.date = xa.date
WHERE true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
AND ds.date < TO_DATE(SYSDATE())
