{{
    config(
        materialized="table",
        snowflake_warehouse="ONDO"
    )
}}

SELECT
    DATE(timestamp) AS date
    , symbol AS token
    , AVG(ABS(underlying_price - price)) AS arbitrage_opportunity
FROM {{ ref("fact_ondo_gm_market_data") }}
GROUP BY 1, 2
ORDER BY 1 DESC