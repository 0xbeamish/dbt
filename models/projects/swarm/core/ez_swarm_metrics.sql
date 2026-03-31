{{
    config(
        materialized="incremental",
        snowflake_warehouse="RWA",
        database="RESULTS",
        schema="EZ_METRICS",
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

WITH tvl_data AS (
    SELECT
        date
        , SUM(tvl) AS tokenized_market_cap
        , SUM(supply_native) AS total_supply_native
        , COUNT(DISTINCT symbol) AS num_of_tokenized_companies
    FROM {{ ref("fact_swarm_stocks_tvl") }}
    WHERE tvl IS NOT NULL
    GROUP BY 1
)
, date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= (SELECT MIN(date) FROM tvl_data)
      AND date < TO_DATE(SYSDATE())
)
, with_filled AS (
    SELECT
        ds.date
        , t.tokenized_market_cap
        , t.total_supply_native
        , t.num_of_tokenized_companies
    FROM date_spine ds
    LEFT JOIN tvl_data t ON ds.date = t.date
)
SELECT
    date
    , 'swarm' AS artemis_id
    , tokenized_market_cap
    , tokenized_market_cap - LAG(tokenized_market_cap) IGNORE NULLS OVER (ORDER BY date) AS tokenized_market_cap_net_change
    , total_supply_native
    , num_of_tokenized_companies
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM with_filled
WHERE true
{{ ez_metrics_incremental('date', backfill_date) }}
AND date < TO_DATE(SYSDATE())
