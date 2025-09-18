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

SELECT 
    date 
    , product_type AS category
    , SUM(rwa_supply_usd) AS tokenized_mcap
FROM {{ ref("agg_rwa_by_product_and_chain") }}
WHERE issuer_id = 'ondo'
GROUP BY 1, 2
ORDER BY 1 DESC