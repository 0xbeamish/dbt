{{
    config(
        materialized="table",
        snowflake_warehouse="BRAINTRUST",
        database="braintrust",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ai_agent_enabled"]
    )
}}

with revenue as (
    SELECT
        date,
        revenue
    FROM {{ ref("fact_braintrust_revenue") }}
)
, market_metrics as (
    {{ get_coingecko_metrics("braintrust") }}
)

, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date between (SELECT min(date) from market_metrics) and to_date(sysdate())
)
SELECT
    date_spine.date,
    'ethereum' as chain,

    -- Standardized Metrics
    -- Market Data
    market_metrics.price,
    market_metrics.market_cap,
    market_metrics.fdmc,

    -- Financial Metrics
    coalesce(revenue.revenue, 0) as revenue,

    -- Other Metrics
    market_metrics.token_turnover_circulating,
    market_metrics.token_turnover_fdv,
FROM date_spine
LEFT JOIN revenue USING(date)
LEFT JOIN market_metrics USING(date)