{{
    config(
        materialized="table",
        snowflake_warehouse="TRON_TVL_SM"
    )
}}

-- Extracts SunSwap V3 pool addresses for TVL calculation
-- Pools are extracted from the SunSwap V3 API pool list
-- Must conform to dim_global_labeled_addresses required columns:
-- address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated

WITH raw_pools AS (
    SELECT
        PARSE_JSON(SOURCE_JSON) AS SOURCE_JSON,
        EXTRACTION_DATE
    FROM {{ source("PROD_LANDING", "RAW_SUNSWAP_V3_POOLS") }}
    -- Get the most recent extraction
    WHERE EXTRACTION_DATE = (
        SELECT MAX(EXTRACTION_DATE)
        FROM {{ source("PROD_LANDING", "RAW_SUNSWAP_V3_POOLS") }}
    )
),

flattened_pools AS (
    SELECT
        f.value:pairAddress::string AS pool_address,
        f.value:token0Address::string AS token0_address,
        f.value:token0Symbol::string AS token0_symbol,
        f.value:token1Address::string AS token1_address,
        f.value:token1Symbol::string AS token1_symbol,
        f.value:liquidity::float AS pool_liquidity,
        r.EXTRACTION_DATE
    FROM raw_pools r,
    LATERAL FLATTEN(input => r.SOURCE_JSON:data) f
    WHERE f.value:pairAddress IS NOT NULL
)

SELECT
    LOWER(pool_address) AS address,
    token0_symbol || '-' || token1_symbol || ' Pool (V3)' AS name,
    'sunswap' AS artemis_application_id,
    'tron' AS chain,
    FALSE AS is_token,
    NULL AS is_fungible,
    'spot_pool' AS type,
    CURRENT_TIMESTAMP() AS last_updated
FROM flattened_pools
WHERE pool_address IS NOT NULL
  AND pool_address != ''
ORDER BY pool_liquidity DESC
