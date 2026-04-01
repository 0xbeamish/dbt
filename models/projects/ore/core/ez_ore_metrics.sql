{{
    config(
        materialized="incremental",
        snowflake_warehouse="ORE",
        database="ORE",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key=["date"],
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
    revenue AS (
        SELECT
            f.date
            , fees_native -- all ORE sent to protocol wallet
        FROM {{ ref('fact_ore_revenue') }} f
    )
    , market_data AS (
        {{ get_coingecko_metrics('ore') }}
    )
    , date_spine AS (
        {{ custom_date_spine(ctes_list=['revenue', 'market_data']) }}
    )

SELECT
    date_spine.date
    , 'ore' as artemis_id

    -- Standardized Metrics

    -- Market Data Metrics
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume
    , market_data.token_turnover_fdv
    , market_data.token_turnover_circulating

    -- Financial Metrics
    , revenue.fees_native as fees_native -- all ORE sent to protocol wallet
    , revenue.fees_native * market_data.price as fees -- USD value of all ORE sent to protocol wallet
    , revenue.fees_native * market_data.price as revenue -- equal to passive_revenue
    , revenue.fees_native * market_data.price as passive_revenue -- 100% of fees are used to buyback
    , revenue.fees_native * market_data.price * 0.9 as buried -- 90% of buybacks are 'buried' (this portion can be reminted)
    , revenue.fees_native * market_data.price * 0.1 as active_revenue -- 10% of buybacks are immediately distributed to stakers

    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN revenue USING (date)
LEFT JOIN market_data USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())
