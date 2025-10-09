{{
    config(
        materialized='table',
        database='usdy',
        schema='core',
        snowflake_warehouse='ONDO',
        tags=['ez_metrics'],
        alias='ez_metrics_by_chain',
    )
}}

SELECT 
    date 
    , chain
    , SUM(rwa_supply_usd) AS tokenized_market_cap
FROM {{ ref("agg_rwa_by_product_and_chain") }}
WHERE issuer_id = 'ondo'
AND symbol = 'USDY'
GROUP BY 1, 2
ORDER BY 1 DESC
