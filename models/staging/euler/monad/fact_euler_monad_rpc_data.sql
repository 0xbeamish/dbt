{{
    config(
        materialized="incremental",
        snowflake_warehouse="MONAD",
        unique_key=["date", "vault_address"],
    )
}}

/*
Euler v2 TVL on Monad
- Uses address balances to calculate TVL (supply - borrow = vault's underlying balance)
- Schema matches fact_euler_*_rpc_data for integration with fact_euler_data_by_vault
- Note: Some fields (interest rates, fees) are not available and are set to 0
*/

WITH
-- Get vault to asset mapping from EVaultCreated events
vault_assets AS (
    SELECT DISTINCT
        LOWER(contract_address) AS vault_address,
        LOWER(decoded_log:asset::STRING) AS asset_address
    FROM {{ ref('fact_monad_decoded_events') }}
    WHERE event_name = 'EVaultCreated'
),

-- Token price mapping from CoinGecko
coingecko_token_map AS (
    SELECT
        LOWER(contract_address) AS token_address,
        coingecko_token_id
    FROM {{ ref("dim_coingecko_token_map") }}
    WHERE chain = 'monad'
),

-- CoinGecko prices
coingecko_prices AS (
    SELECT
        coingecko_id,
        date,
        shifted_token_price_usd AS price
    FROM {{ ref("fact_coingecko_token_date_adjusted_gold") }}
    WHERE date >= '2025-01-01'
    {% if is_incremental() %}
        AND date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

-- Token decimals for Monad tokens (no hardcoded prices - use CoinGecko or WMON proxy)
token_metadata AS (
    -- Stablecoins (6 decimals)
    SELECT LOWER('0x754704bc059f8c67012fed69bc8a327a5aafb603') AS token_address, 6 AS decimals, 'USDC' AS symbol, FALSE AS use_wmon_price
    UNION ALL SELECT LOWER('0xe7cd86e13ac4309349f30b3435a9d337750fc82d'), 6, 'USDT', FALSE
    UNION ALL SELECT LOWER('0x00000000efe302beaa2b3e6e1b18d08d69a9012a'), 6, 'AUSD', FALSE
    -- Native/wrapped tokens (18 decimals) - MON LSTs use WMON price
    UNION ALL SELECT LOWER('0x3bd359c1119da7da1d913d1c4d2b7c461115433a'), 18, 'WMON', FALSE
    UNION ALL SELECT LOWER('0xa3227c5969757783154c60bf0bc1944180ed81b9'), 18, 'sMON', TRUE  -- Use WMON price
    UNION ALL SELECT LOWER('0x1b68626dca36c7fe922fd2d55e4f631d962de19c'), 18, 'shMON', TRUE  -- Use WMON price
    UNION ALL SELECT LOWER('0x8498312a6b3cbd158bf0c93abdcf29e6e4f55081'), 18, 'gMON', TRUE  -- Use WMON price
    UNION ALL SELECT LOWER('0x760afe86e5de5fa0ee542fc7b7b713e1c5425701'), 18, 'shMON2', TRUE  -- Use WMON price
    -- ETH derivatives (18 decimals)
    UNION ALL SELECT LOWER('0xee8c0e9f1bffb4eb878d8f15f368a02a35481242'), 18, 'WETH', FALSE
    UNION ALL SELECT LOWER('0x10aeaf63194db8d453d4d85a06e5efe1dd0b5417'), 18, 'wstETH', FALSE
    UNION ALL SELECT LOWER('0x5f00c87e7dd3e37b25bedf5a0f9df7917a89d6a0'), 18, 'weETH', FALSE
    UNION ALL SELECT LOWER('0x26e6c373e4b4b5c7bbfc9e7a05ab79d7da7bd006'), 18, 'ezETH', FALSE
    -- BTC derivatives (8 decimals) - LBTC uses WBTC price
    UNION ALL SELECT LOWER('0x0555e30da8f98308edb960aa94c0db47230d2b9c'), 8, 'WBTC', FALSE
    UNION ALL SELECT LOWER('0x5f4c5ec50ed1bde77d06e4d05d498dc5a1df2b0f'), 8, 'LBTC', FALSE  -- Use WBTC price via CoinGecko mapping
    -- Gold (6 decimals)
    UNION ALL SELECT LOWER('0x01bff41798a0bcf287b996046ca68b395dbc1071'), 6, 'XAUT', FALSE
),

-- WMON prices for MON LST proxy pricing
wmon_prices AS (
    SELECT
        date,
        shifted_token_price_usd AS price
    FROM {{ ref("fact_coingecko_token_date_adjusted_gold") }}
    WHERE coingecko_id = 'wrapped-monad'
        AND date >= '2025-01-01'
    {% if is_incremental() %}
        AND date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

-- Get vault balances from address balances
-- The vault's balance of its underlying asset = TVL (supply - borrow)
vault_balances AS (
    SELECT
        DATE(b.block_timestamp) AS date,
        LOWER(b.address) AS vault_address,
        LOWER(b.contract_address) AS token_address,
        MAX_BY(b.balance_raw, b.block_timestamp) AS balance_raw
    FROM {{ ref("fact_monad_address_balances") }} b
    INNER JOIN vault_assets va ON LOWER(b.address) = va.vault_address
    WHERE b.balance_raw > 0
    {% if is_incremental() %}
        AND b.block_timestamp >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
    GROUP BY 1, 2, 3
),

-- Join vault balances with asset info and prices
vault_tvl AS (
    SELECT
        vb.date,
        vb.vault_address,
        va.asset_address,
        vb.token_address,
        tm.symbol,
        tm.decimals,
        vb.balance_raw,
        vb.balance_raw / POWER(10, COALESCE(tm.decimals, 18)) AS balance_native,
        -- Use WMON price for MON LSTs, otherwise use CoinGecko price
        COALESCE(
            CASE WHEN tm.use_wmon_price THEN wp.price ELSE cp.price END,
            0
        ) AS token_price_usd,
        (vb.balance_raw / POWER(10, COALESCE(tm.decimals, 18))) * COALESCE(
            CASE WHEN tm.use_wmon_price THEN wp.price ELSE cp.price END,
            0
        ) AS balance_usd
    FROM vault_balances vb
    INNER JOIN vault_assets va ON vb.vault_address = va.vault_address
    LEFT JOIN token_metadata tm ON vb.token_address = tm.token_address
    LEFT JOIN coingecko_token_map ctm ON vb.token_address = ctm.token_address
    LEFT JOIN coingecko_prices cp ON ctm.coingecko_token_id = cp.coingecko_id AND vb.date = cp.date
    LEFT JOIN wmon_prices wp ON vb.date = wp.date
    -- Only include the underlying asset balance (not other tokens the vault might hold)
    WHERE vb.token_address = va.asset_address
)

SELECT
    -- Identifiers
    date,
    vault_address,
    NULL AS vault_name,
    asset_address,
    symbol,
    symbol AS name,
    'monad' AS chain,

    -- Core metrics (native units)
    -- For address balance approach: balance = supply - borrow = cash (TVL)
    0 AS total_borrows_native,  -- Not directly available from balances
    balance_native AS total_assets_native,  -- Approximation
    balance_native AS cash_native,  -- This is the TVL
    balance_native AS total_supply_native,
    0 AS accumulated_fees_native,

    -- Core metrics (USD)
    0 AS total_borrows_usd,
    balance_usd AS total_assets_usd,
    balance_usd AS cash_usd,  -- This is the TVL in USD
    balance_usd AS total_supply_usd,
    0 AS accumulated_fees_usd,

    -- Utilization metrics
    0 AS utilization_rate,  -- Not available
    1 AS share_price,

    -- Interest rates (not available)
    0 AS daily_borrow_rate,
    0 AS borrow_apr,

    -- Fee rates (not available)
    0 AS interest_fee_rate,
    0 AS protocol_fee_share_rate,

    -- Fee calculations (not available)
    0 AS gross_interest_native,
    0 AS gross_interest_usd,
    0 AS total_fees_native,
    0 AS total_fees_usd,
    0 AS protocol_fees_native,
    0 AS protocol_fees_usd,
    0 AS governor_fees_native,
    0 AS governor_fees_usd,
    0 AS supplier_earnings_native,
    0 AS supplier_earnings_usd,
    0 AS supplier_apr,

    -- Raw data
    token_price_usd,
    decimals,
    NULL AS fee_receiver,
    NULL AS protocol_fee_receiver

FROM vault_tvl
WHERE date < TO_DATE(SYSDATE())
    AND balance_native > 0
ORDER BY date DESC, vault_address
