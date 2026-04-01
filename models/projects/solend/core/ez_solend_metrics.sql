{{
    config(
        materialized="incremental",
        unique_key="date",
        snowflake_warehouse="SOLEND",
        database="solend",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

-- Aggregate Solend TVL metrics from balance data with proper pricing
-- Uses underlying token prices for collateral tokens (cUSDC -> USDC price)
-- Uses day-over-day fee balance increases to calculate revenue

WITH lending_balances AS (
    SELECT
        date,
        SUM(balance) AS available_liquidity_usd
    FROM {{ ref("fact_solend_lending_pool_balances") }}
    WHERE balance IS NOT NULL
    GROUP BY date
)

, revenue as (
    select
        date,
        sum(daily_revenue) as daily_revenue
    from {{ ref("fact_solend_fee_pool_revenue") }}
    group by date
)

, market_metrics AS ( {{ get_coingecko_metrics("save") }} )

, date_spine as (
    {{ custom_date_spine(ctes_list=["lending_balances", "revenue", "market_metrics"]) }}
)

SELECT
    date_spine.date
    , 'solend' as artemis_id

    -- Standardized Metrics

    -- Market Metrics
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume
    
    -- Usage Metrics
    , lending_balances.available_liquidity_usd as tvl

    , revenue.daily_revenue as revenue


    -- Timestamps
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN lending_balances using(date)
LEFT JOIN market_metrics using(date)
LEFT JOIN revenue using(date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
