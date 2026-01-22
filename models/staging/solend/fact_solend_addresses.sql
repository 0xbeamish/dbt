{{
    config(
        materialized="table",
        snowflake_warehouse="SOLEND"
    )
}}

-- Extract Save (Solend) lending protocol addresses from market configs
-- Tracks three address types per reserve:
-- 1. lending_pool: Holds available liquidity (underlying tokens)
-- 2. collateral_pool: Holds collateral tokens representing borrows
-- 3. fee_pool: Receives protocol interest fees

WITH raw_markets AS (
    SELECT
        PARSE_JSON(SOURCE_JSON) AS SOURCE_JSON,
        EXTRACTION_DATE
    FROM {{ source("PROD_LANDING", "RAW_SOLEND_MARKETS_CONFIG") }}
    WHERE EXTRACTION_DATE = (
        SELECT MAX(EXTRACTION_DATE)
        FROM {{ source("PROD_LANDING", "RAW_SOLEND_MARKETS_CONFIG") }}
    )
),

flattened_reserves AS (
    SELECT
        m.value:name::string AS market_name,
        r.value:liquidityToken:symbol::string AS token_symbol,
        r.value:liquidityToken:mint::string AS underlying_mint,
        r.value:liquidityAddress::string AS liquidity_address,
        r.value:collateralSupplyAddress::string AS collateral_supply_address,
        r.value:liquidityFeeReceiverAddress::string AS fee_receiver_address,
        raw_markets.EXTRACTION_DATE
    FROM raw_markets,
    LATERAL FLATTEN(input => raw_markets.SOURCE_JSON) m,
    LATERAL FLATTEN(input => m.value:reserves) r
    WHERE r.value:liquidityAddress IS NOT NULL
),

-- Liquidity pools (available assets)
liquidity_pools AS (
    SELECT
        LOWER(liquidity_address) AS address,
        token_symbol || ' Lending Pool (' || market_name || ')' AS name,
        'solend' AS artemis_application_id,
        'solana' AS chain,
        NULL AS is_token,
        NULL AS is_fungible,
        'lending_pool' AS type,
        CURRENT_TIMESTAMP() AS last_updated
    FROM flattened_reserves
    WHERE liquidity_address IS NOT NULL
      AND liquidity_address != ''
),

-- Collateral pools (borrowed assets as collateral tokens)
collateral_pools AS (
    SELECT
        LOWER(collateral_supply_address) AS address,
        'c' || token_symbol || ' Collateral Pool (' || market_name || ')' AS name,
        'solend' AS artemis_application_id,
        'solana' AS chain,
        NULL AS is_token,
        NULL AS is_fungible,
        'collateral_pool' AS type,
        CURRENT_TIMESTAMP() AS last_updated
    FROM flattened_reserves
    WHERE collateral_supply_address IS NOT NULL
      AND collateral_supply_address != ''
),

-- Fee receiver pools (protocol revenue)
fee_pools AS (
    SELECT
        LOWER(fee_receiver_address) AS address,
        token_symbol || ' Fee Pool (' || market_name || ')' AS name,
        'solend' AS artemis_application_id,
        'solana' AS chain,
        NULL AS is_token,
        NULL AS is_fungible,
        'fee_pool' AS type,
        CURRENT_TIMESTAMP() AS last_updated
    FROM flattened_reserves
    WHERE fee_receiver_address IS NOT NULL
      AND fee_receiver_address != ''
)

-- Union all three address types
SELECT
    address,
    name,
    artemis_application_id,
    chain,
    is_token,
    is_fungible,
    type,
    last_updated
FROM liquidity_pools

UNION ALL

SELECT
    address,
    name,
    artemis_application_id,
    chain,
    is_token,
    is_fungible,
    type,
    last_updated
FROM collateral_pools

UNION ALL

SELECT
    address,
    name,
    artemis_application_id,
    chain,
    is_token,
    is_fungible,
    type,
    last_updated
FROM fee_pools
