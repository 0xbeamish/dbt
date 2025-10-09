{{
    config(
        materialized='table',
        database='ondo',
        schema='core',
        snowflake_warehouse='ONDO',
        tags=['ez_metrics'],
        alias='ez_metrics_by_category',
    )
}}

WITH max_stock_date AS (
    SELECT MAX(date) AS max_date
    FROM {{ ref("agg_rwa_by_product_and_chain") }}
    WHERE issuer_id = 'ondo' 
        AND product_type = 'Stock'
)

SELECT 
    date 
    , product_type AS category
    , SUM(rwa_supply_usd) AS tokenized_market_cap
FROM {{ ref("agg_rwa_by_product_and_chain") }}
WHERE issuer_id = 'ondo'
    AND date <= (SELECT max_date FROM max_stock_date) -- because some Ondo GM data from their API lags by one day, ensure we only include data up to the max stock date
GROUP BY 1, 2
ORDER BY 1 DESC
