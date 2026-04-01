{{
    config(
        materialized="table",
        snowflake_warehouse="KAMINO",
        database="kamino",
        schema="core",
        alias="ez_metrics_by_token_type",
        tags=["ai_agent_enabled", "production"]
    )
}}

with lending_metrics as (
    SELECT
        date
        , CASE WHEN symbol in ('SOL', 'USDC', 'PYUSD', 'PRIME', 'JLP', 'syrupUSDC', 'cbBTC') THEN symbol
            WHEN symbol ilike '%usdt%' or symbol in ('CASH') or symbol ilike '%eur%' THEN 'Other Stable'
            WHEN RIGHT(symbol, 1) = 'x' THEN 'xStocks'
            WHEN symbol in ('POPCAT', 'WIF', 'MEW', 'FARTCOIN', 'PENGU', 'WEN') THEN 'Meme'
            WHEN symbol ilike '%sol' or symbol = 'INF' THEN 'SOL LST'
            ELSE 'Other'
        END as token_type
        , sum(borrow_tvl) as borrow_tvl
        , sum(deposit_tvl) as deposit_tvl
        , sum(tvl) as tvl
        , sum(interest_fees_accrued) as interest_fees_accrued
    FROM {{ ref("agg_kamino_metrics_by_token_daily") }}
    GROUP BY 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['lending_metrics'], column_name='token_type') }}
)

SELECT
    date_spine.date,
    date_spine.token_type,
    lending_metrics.borrow_tvl as lending_loans,
    lending_metrics.deposit_tvl as lending_deposits,
    lending_metrics.tvl,
    lending_metrics.interest_fees_accrued as lending_fees
FROM date_spine
LEFT JOIN lending_metrics using (date, token_type)
