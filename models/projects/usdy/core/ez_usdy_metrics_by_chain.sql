{{
    config(
        materialized='table',
        database='usdy',
        schema='core',
        snowflake_warehouse='ONDO',
        group="ez_metrics",
        tags=['ez_metrics', 'ai_agent_enabled', 'production'],
        alias='ez_metrics_by_chain',
    )
}}

WITH date_chain_spine AS (
    SELECT 
        date, 
        chain
    FROM {{ ref("dim_date_spine") }}
    CROSS JOIN (SELECT DISTINCT chain FROM {{ ref("agg_rwa_by_product_and_chain") }} WHERE issuer_id = 'ondo' AND symbol = 'USDY')
    WHERE date >= (SELECT MIN(date) FROM {{ ref("agg_rwa_by_product_and_chain") }} WHERE issuer_id = 'ondo' AND symbol = 'USDY')
    AND date < to_date(sysdate())
)

SELECT 
    dcs.date 
    , dcs.chain
    , SUM(agg_rwa.rwa_supply_usd) AS tokenized_market_cap
FROM date_chain_spine dcs
LEFT JOIN {{ ref("agg_rwa_by_product_and_chain") }} agg_rwa ON dcs.date = agg_rwa.date AND dcs.chain = agg_rwa.chain AND issuer_id = 'ondo' AND symbol = 'USDY'
GROUP BY 1, 2
ORDER BY 1 DESC
