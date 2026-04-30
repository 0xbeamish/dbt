{{ config(materialized='table', snowflake_warehouse='HYPERLIQUID') }}

WITH holders AS (
    SELECT
        date 
        , quote_asset AS token -- for perp holders we're looking at quote_asset since that is what they must hold to collateralize the perp position
        , from_address
    FROM {{ source('PC_DBT_DB', 'fact_hyperliquid_perp_balances') }}
    WHERE position_value > 0

    UNION ALL 

    SELECT 
        date 
        , base_asset AS token
        , from_address
    FROM {{ source('PC_DBT_DB', 'fact_hyperliquid_spot_balances') }}
    WHERE total > 0
)

SELECT 
    date 
    , token
    , COUNT(DISTINCT(from_address)) AS holder_dau
FROM holders
GROUP BY 1, 2