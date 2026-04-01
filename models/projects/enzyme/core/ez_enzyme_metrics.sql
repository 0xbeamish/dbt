{{
    config(
        materialized='incremental',
        snowflake_warehouse='ENZYME',
        database='ENZYME',
        schema='core',
        alias='ez_metrics',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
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
        WHERE date between '2017-02-21' and to_date(sysdate())
    )
    , token_holders AS (
        SELECT
            date
            , token_holder_count
        FROM {{ ref("fact_enzyme_token_holders") }}
    )
    , market_data AS (
        {{ get_coingecko_metrics("melon") }}
    )

SELECT
    ds.date
    , 'enzyme' AS artemis_id

    -- Standardized Metrics

    -- Token Data
    , md.price
    , md.market_cap
    , md.fdmc
    , md.token_volume

    -- Usage Data
    , th.token_holder_count

    -- Turnover Metrics
    , md.token_turnover_circulating
    , md.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine ds
LEFT JOIN token_holders th USING (date)
LEFT JOIN market_data md USING (date)
WHERE true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
AND ds.date < to_date(sysdate())

