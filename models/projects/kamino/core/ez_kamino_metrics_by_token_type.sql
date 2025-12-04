{{
    config(
        materialized="table",
        snowflake_warehouse="KAMINO",
        database="kamino",
        schema="core",
        alias="ez_metrics_by_token_type",
    )
}}

with lending_metrics as (
    SELECT 
        date
        , CASE WHEN symbol = 'SOL' THEN 'SOL'
            WHEN symbol = 'USDC' THEN 'USDC'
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

SELECT 
    date,
    token_type,
    borrow_tvl as lending_loans,
    deposit_tvl as lending_deposits,
    tvl,
    interest_fees_accrued as lending_fees
FROM lending_metrics