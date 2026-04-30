{{ config(materialized='table', snowflake_warehouse='HYPERLIQUID') }}

SELECT
    date 
    , quote_asset -- for perp holders we're looking at quote_asset since that is what they must hold to collateralize the perp position
    , COUNT(DISTINCT(from_address)) AS holder_dau
FROM {{ source('PC_DBT_DB', 'fact_hyperliquid_perp_balances') }}
WHERE position_value > 0
GROUP BY 1, 2
