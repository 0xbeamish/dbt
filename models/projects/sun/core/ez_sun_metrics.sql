{{ 
    config(
        materialized='incremental',
        snowflake_warehouse='SUN',
        database='SUN',
        schema='core',
        alias='ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    supply_revenue_metrics AS (
        SELECT
            date,
            gross_emissions_native,
            burns_native,
            revenue_native,
            revenue,
            total_supply_native,
            outstanding_supply_native,
            circulating_supply_native
        FROM {{ ref("fact_sun_supply_revenue") }}
    )
    , market_data AS (
        {{ get_coingecko_metrics("sun-token") }}
    )
    , dex_tvl AS (
        SELECT
            date,
            SUM(tvl_usd) as tvl_usd
        FROM {{ ref("fact_sun_dex_tvl") }}
        GROUP BY date
    )
SELECT
    sr.date -- fact_sun_supply_revenue already has a date spine
    , 'sun' as artemis_id

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Financial Statements
    , sr.revenue_native
    , sr.revenue AS passive_revenue
    , sr.revenue
    , sr.revenue - (sr.gross_emissions_native * market_data.price) as earnings

    -- Supply Data
    , sr.total_supply_native
    , sr.outstanding_supply_native
    , sr.circulating_supply_native
    , CASE WHEN sr.date = '2021-05-24' THEN 0 ELSE sr.gross_emissions_native END AS gross_emissions_native -- Excluding TGE
    , sr.burns_native

    -- Token Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- SunSwap DEX Metrics
    , dex_tvl.tvl_usd AS tvl

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM supply_revenue_metrics sr
LEFT JOIN market_data USING (date)
LEFT JOIN dex_tvl USING (date)
WHERE true
{{ ez_metrics_incremental('sr.date', backfill_date) }}
AND sr.date < to_date(sysdate())