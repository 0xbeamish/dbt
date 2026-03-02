{{
    config(
        materialized="incremental",
        snowflake_warehouse="MONAD",
        unique_key=["date", "atoken_address"],
    )
}}

/*
Neverland (Aave v3 fork) TVL on Monad
- Uses address balances for aToken contracts (aToken's balance of underlying = TVL)
- aToken contracts discovered via ReserveInitialized events
- PoolConfigurator: 0x193672b2454850ee247435e365a87f7cb857a0f7
- Forward-fills balances to ensure continuous daily TVL data

Pricing:
- Primary: CoinGecko prices via dim_coingecko_token_map
- MON LSTs (gMON, sMON, shMON): Use WMON price as 1:1 proxy
- Tokens without pricing (loAZND): Excluded from TVL
*/

WITH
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

-- Token decimals and pricing flags (no hardcoded prices)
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
    -- ETH derivatives (18 decimals)
    UNION ALL SELECT LOWER('0xee8c0e9f1bffb4eb878d8f15f368a02a35481242'), 18, 'WETH', FALSE
    UNION ALL SELECT LOWER('0x10aeaf63194db8d453d4d85a06e5efe1dd0b5417'), 18, 'wstETH', FALSE
    UNION ALL SELECT LOWER('0x5f00c87e7dd3e37b25bedf5a0f9df7917a89d6a0'), 18, 'weETH', FALSE
    -- BTC derivatives (8 decimals)
    UNION ALL SELECT LOWER('0x0555e30da8f98308edb960aa94c0db47230d2b9c'), 8, 'WBTC', FALSE
    UNION ALL SELECT LOWER('0x5f4c5ec50ed1bde77d06e4d05d498dc5a1df2b0f'), 8, 'LBTC', FALSE
    -- Yield-bearing stablecoins (6 decimals) - priced via CoinGecko
    UNION ALL SELECT LOWER('0x103222f020e98bba0ad9809a011fdf8e6f067496'), 6, 'earnAUSD', FALSE
    -- Tokens without pricing - explicitly listed but will be excluded due to NULL price
    UNION ALL SELECT LOWER('0x9c82eb49b51f7dc61e22ff347931ca32adc6cd90'), 18, 'loAZND', FALSE
),

-- aToken to underlying asset mapping from ReserveInitialized events
atoken_assets AS (
    SELECT
        LOWER(decoded_log:aToken::STRING) AS atoken_address,
        LOWER(decoded_log:asset::STRING) AS underlying_asset
    FROM {{ ref('fact_monad_decoded_events') }}
    WHERE LOWER(contract_address) = LOWER('0x193672b2454850ee247435e365a87f7cb857a0f7')
        AND event_name = 'ReserveInitialized'
        AND decoded_log:aToken::STRING IS NOT NULL
),

-- Get aToken's balance of underlying asset (= TVL for that reserve)
atoken_balances AS (
    SELECT
        DATE(b.block_timestamp) AS date,
        am.atoken_address,
        am.underlying_asset,
        MAX_BY(b.balance_raw, b.block_timestamp) AS balance_raw
    FROM atoken_assets am
    INNER JOIN {{ ref("fact_monad_address_balances") }} b
        ON LOWER(b.address) = am.atoken_address
        AND LOWER(b.contract_address) = am.underlying_asset
    WHERE b.balance_raw > 0
    {% if is_incremental() %}
        AND b.block_timestamp >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
    GROUP BY 1, 2, 3
),

-- Get first date each aToken was seen (for date spine)
atoken_start_dates AS (
    SELECT
        atoken_address,
        underlying_asset,
        MIN(date) AS first_date
    FROM atoken_balances
    GROUP BY atoken_address, underlying_asset
),

-- Date spine per aToken - ensures continuous daily data
date_spine AS (
    SELECT
        ds.date,
        asd.atoken_address,
        asd.underlying_asset
    FROM {{ ref("dim_date_spine") }} ds
    CROSS JOIN atoken_start_dates asd
    WHERE ds.date >= asd.first_date
        AND ds.date < TO_DATE(SYSDATE())
    {% if is_incremental() %}
        AND ds.date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

-- Forward-fill balances to handle days without balance updates
balance_forward_filled AS (
    SELECT
        dsp.date,
        dsp.atoken_address,
        dsp.underlying_asset,
        LAST_VALUE(ab.balance_raw IGNORE NULLS) OVER (
            PARTITION BY dsp.atoken_address, dsp.underlying_asset ORDER BY dsp.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS balance_raw
    FROM date_spine dsp
    LEFT JOIN atoken_balances ab
        ON dsp.date = ab.date
        AND dsp.atoken_address = ab.atoken_address
        AND dsp.underlying_asset = ab.underlying_asset
),

-- Calculate TVL in USD
-- Price priority: CoinGecko > WMON price (for MON LSTs) > Excluded
asset_tvl_usd AS (
    SELECT
        bff.date,
        bff.atoken_address,
        bff.underlying_asset,
        bff.balance_raw,
        tm.decimals,
        tm.symbol,
        -- Use WMON price for MON LSTs, otherwise use CoinGecko price
        COALESCE(
            CASE WHEN tm.use_wmon_price THEN wp.price ELSE cp.price END,
            0
        ) AS price,
        CASE
            WHEN tm.decimals IS NOT NULL AND COALESCE(
                CASE WHEN tm.use_wmon_price THEN wp.price ELSE cp.price END,
                0
            ) > 0 THEN
                (bff.balance_raw / POWER(10, tm.decimals)) * COALESCE(
                    CASE WHEN tm.use_wmon_price THEN wp.price ELSE cp.price END,
                    0
                )
            ELSE 0
        END AS tvl_usd,
        bff.balance_raw / POWER(10, COALESCE(tm.decimals, 18)) AS supply_native
    FROM balance_forward_filled bff
    LEFT JOIN token_metadata tm ON bff.underlying_asset = tm.token_address
    LEFT JOIN coingecko_token_map ctm ON bff.underlying_asset = ctm.token_address
    LEFT JOIN coingecko_prices cp ON ctm.coingecko_token_id = cp.coingecko_id AND bff.date = cp.date
    LEFT JOIN wmon_prices wp ON bff.date = wp.date
)

SELECT
    date,
    atoken_address,
    underlying_asset,
    symbol AS underlying_symbol,
    supply_native,
    tvl_usd AS tvl,
    'neverland' AS protocol,
    'monad' AS chain
FROM asset_tvl_usd
WHERE balance_raw > 0
    AND tvl_usd > 0  -- Exclude assets without pricing (loAZND, etc.)
ORDER BY date DESC, atoken_address
