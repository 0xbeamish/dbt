{{ config(materialized='table') }}

-- Including all base assets here, not just stablecoins

SELECT
    date 
    , base_asset -- spot tokens held are reflected as the base_asset; ie: if you hold 1000 USDC, the base_asset is USDC
    , COUNT(DISTINCT(from_address)) AS holder_dau
FROM {{ source('HYPERLIQUID_DATA', 'fact_hyperliquid_spot_balances') }}
WHERE total > 0
GROUP BY 1, 2
