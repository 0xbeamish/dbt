{{
    config(
        materialized="incremental",
        snowflake_warehouse="MONAD",
        unique_key=["date", "pool"],
    )
}}

/*
Curve TVL by Pool on Monad
- Uses address balances for Curve pool contracts discovered via TokenExchange events
- Schema matches other fact_curve_*_tvl_by_pool tables for integration with ez_curve_metrics_by_chain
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

-- Token decimals for Monad
-- Flags: use_wmon_price for MON LSTs (1:1 proxy pricing)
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
    UNION ALL SELECT LOWER('0x26e6c373e4b4b5c7bbfc9e7a05ab79d7da7bd006'), 18, 'ezETH', FALSE
    -- BTC (8 decimals) - WBTC and LBTC have CoinGecko pricing
    UNION ALL SELECT LOWER('0x0555e30da8f98308edb960aa94c0db47230d2b9c'), 8, 'WBTC', FALSE
    UNION ALL SELECT LOWER('0x5f4c5ec50ed1bde77d06e4d05d498dc5a1df2b0f'), 8, 'LBTC', FALSE
    -- Gold (6 decimals)
    UNION ALL SELECT LOWER('0x01bff41798a0bcf287b996046ca68b395dbc1071'), 6, 'XAUT', FALSE
    -- Mu Digital tokens (18 decimals) - no pricing available, will be excluded
    UNION ALL SELECT LOWER('0x4917a5ec9fcb5e10f47cbb197abe6ab63be81fe8'), 18, 'AZND', FALSE
    UNION ALL SELECT LOWER('0x9c82eb49b51f7dc61e22ff347931ca32adc6cd90'), 18, 'LOAZND', FALSE  -- Excluded (no CoinGecko price)
    UNION ALL SELECT LOWER('0x336d414754967c6682b5a665c7daf6f1409e63e8'), 18, 'MUBOND', FALSE
    -- EXCLUDED: Unidentified BTC derivatives discovered in Curve pools
    -- These tokens are excluded from TVL until properly identified to avoid data integrity issues.
    -- If they use rebasing, wrapped-with-fees, or derivative mechanisms, pricing would be inaccurate.
    -- To re-enable: identify token contracts, verify peg mechanism, and add with appropriate pricing.
    -- Addresses for future verification:
    --   0xb0f70c0bd6fd87dbeb7c10dc692a2a6106817072 (found in BTC pools, 8 decimals)
    --   0xecac9c5f704e954931349da37f60e39f515c11c1 (found in BTC pools, 8 decimals)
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

-- Curve pools discovered from TokenExchange events
curve_pools AS (
    SELECT DISTINCT
        LOWER(contract_address) AS pool_address
    FROM {{ ref('fact_monad_decoded_events') }}
    WHERE event_name = 'TokenExchange'
),

-- Get pool token balances from address_balances
pool_balances AS (
    SELECT
        DATE(block_timestamp) AS date,
        LOWER(address) AS pool_address,
        LOWER(contract_address) AS token_address,
        MAX_BY(balance_raw, block_timestamp) AS balance_raw
    FROM {{ ref("fact_monad_address_balances") }}
    WHERE LOWER(address) IN (SELECT pool_address FROM curve_pools)
        AND balance_raw > 0
    {% if is_incremental() %}
        AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
    GROUP BY 1, 2, 3
),

-- Calculate USD values
-- Price priority: CoinGecko > WMON price (for MON LSTs) > Excluded (0)
pool_token_values AS (
    SELECT
        pb.date,
        pb.pool_address,
        pb.token_address,
        pb.balance_raw,
        tm.decimals,
        COALESCE(
            cp.price,
            CASE WHEN tm.use_wmon_price THEN wp.price ELSE NULL END,
            0
        ) AS price,
        CASE
            WHEN tm.decimals IS NOT NULL AND COALESCE(
                cp.price,
                CASE WHEN tm.use_wmon_price THEN wp.price ELSE NULL END
            ) IS NOT NULL THEN
                (pb.balance_raw / POWER(10, tm.decimals)) * COALESCE(
                    cp.price,
                    CASE WHEN tm.use_wmon_price THEN wp.price ELSE NULL END
                )
            ELSE 0
        END AS balance_usd
    FROM pool_balances pb
    LEFT JOIN token_metadata tm ON pb.token_address = tm.token_address
    LEFT JOIN coingecko_token_map ctm ON pb.token_address = ctm.token_address
    LEFT JOIN coingecko_prices cp ON ctm.coingecko_token_id = cp.coingecko_id AND pb.date = cp.date
    LEFT JOIN wmon_prices wp ON pb.date = wp.date
),

-- Aggregate TVL by pool
pool_tvl AS (
    SELECT
        date,
        pool_address AS pool,
        SUM(balance_usd) AS tvl
    FROM pool_token_values
    GROUP BY 1, 2
)

SELECT
    date,
    'monad' AS chain,
    'curve' AS app,
    'DeFi' AS category,
    pool,
    tvl
FROM pool_tvl
WHERE date < TO_DATE(SYSDATE())
    AND tvl > 0
ORDER BY date DESC, pool
