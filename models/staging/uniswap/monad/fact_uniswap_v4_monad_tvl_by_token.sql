{{
    config(
        materialized="incremental",
        snowflake_warehouse="MONAD",
        unique_key=["date", "chain", "token"],
    )
}}

/*
Uniswap V4 TVL by Token on Monad
- Uses address balances from PoolManager contract and hooks
- Schema matches other fact_uniswap_v4_*_tvl_by_token tables for integration
- PoolManager: 0x188d586ddcf52439676ca21a244753fa19f9ea8e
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
token_metadata AS (
    SELECT LOWER('0x754704bc059f8c67012fed69bc8a327a5aafb603') AS token_address, 6 AS decimals, 'USDC' AS symbol
    UNION ALL SELECT LOWER('0xe7cd86e13ac4309349f30b3435a9d337750fc82d'), 6, 'USDT'
    UNION ALL SELECT LOWER('0x00000000efe302beaa2b3e6e1b18d08d69a9012a'), 6, 'AUSD'
    UNION ALL SELECT LOWER('0x3bd359c1119da7da1d913d1c4d2b7c461115433a'), 18, 'WMON'
    UNION ALL SELECT LOWER('0xee8c0e9f1bffb4eb878d8f15f368a02a35481242'), 18, 'WETH'
    UNION ALL SELECT LOWER('0x10aeaf63194db8d453d4d85a06e5efe1dd0b5417'), 18, 'wstETH'
    UNION ALL SELECT LOWER('0x0555e30da8f98308edb960aa94c0db47230d2b9c'), 8, 'WBTC'
    UNION ALL SELECT LOWER('0x5f4c5ec50ed1bde77d06e4d05d498dc5a1df2b0f'), 8, 'LBTC'
    UNION ALL SELECT LOWER('0x01bff41798a0bcf287b996046ca68b395dbc1071'), 6, 'XAUT'
    UNION ALL SELECT LOWER('0x5f00c87e7dd3e37b25bedf5a0f9df7917a89d6a0'), 18, 'weETH'
    UNION ALL SELECT LOWER('0x26e6c373e4b4b5c7bbfc9e7a05ab79d7da7bd006'), 18, 'ezETH'
),

-- Uniswap V4 PoolManager address
pool_manager AS (
    SELECT LOWER('0x188d586ddcf52439676ca21a244753fa19f9ea8e') AS address
),

-- Get hooks from pool creation events
hooks AS (
    SELECT DISTINCT LOWER(decoded_log:hooks::STRING) AS address
    FROM {{ ref('fact_monad_decoded_events') }}
    WHERE LOWER(contract_address) = (SELECT address FROM pool_manager)
        AND event_name = 'Initialize'
        AND decoded_log:hooks::STRING IS NOT NULL
        AND LOWER(decoded_log:hooks::STRING) <> '0x0000000000000000000000000000000000000000'
),

-- All addresses to track (PoolManager + hooks)
tracked_addresses AS (
    SELECT address FROM pool_manager
    UNION
    SELECT address FROM hooks
),

-- Get token balances from address_balances
token_balances AS (
    SELECT
        DATE(block_timestamp) AS date,
        LOWER(contract_address) AS token_address,
        MAX_BY(balance_raw, block_timestamp) AS balance_raw
    FROM {{ ref("fact_monad_address_balances") }}
    WHERE LOWER(address) IN (SELECT address FROM tracked_addresses)
        AND balance_raw > 0
    {% if is_incremental() %}
        AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
    GROUP BY 1, 2
),

-- Token start dates for date spine
token_start_dates AS (
    SELECT
        token_address,
        MIN(date) AS first_date
    FROM token_balances
    GROUP BY token_address
),

-- Date spine per token
date_spine AS (
    SELECT
        ds.date,
        'monad' AS chain,
        tsd.token_address AS token
    FROM {{ ref("dim_date_spine") }} ds
    CROSS JOIN token_start_dates tsd
    WHERE ds.date >= tsd.first_date
        AND ds.date < TO_DATE(SYSDATE())
    {% if is_incremental() %}
        AND ds.date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

-- Forward fill balances
balance_forward_filled AS (
    SELECT
        dsp.date,
        dsp.chain,
        dsp.token,
        LAST_VALUE(tb.balance_raw IGNORE NULLS) OVER (
            PARTITION BY dsp.token ORDER BY dsp.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS balance_raw
    FROM date_spine dsp
    LEFT JOIN token_balances tb
        ON dsp.date = tb.date
        AND dsp.token = tb.token_address
),

-- Calculate TVL
tvl_calculation AS (
    SELECT
        bff.date,
        bff.chain,
        bff.token,
        bff.balance_raw,
        tm.decimals,
        COALESCE(cp.price, 0) AS price,
        (bff.balance_raw / COALESCE(POWER(10, tm.decimals), 1e18)) * COALESCE(cp.price, 0) AS tvl
    FROM balance_forward_filled bff
    LEFT JOIN token_metadata tm ON bff.token = tm.token_address
    LEFT JOIN coingecko_token_map ctm ON bff.token = ctm.token_address
    LEFT JOIN coingecko_prices cp ON ctm.coingecko_token_id = cp.coingecko_id AND bff.date = cp.date
)

SELECT
    date,
    chain,
    token,
    tvl
FROM tvl_calculation
WHERE tvl IS NOT NULL
    AND tvl > 0
    -- Filter out data quality issues: TVL > $1B likely indicates decimal/balance feed errors.
    -- This cap is 50x higher than Monad's total expected TVL (~$20-30M per protocol),
    -- so it won't filter legitimate data while catching obvious outliers.
    AND tvl < 1000000000
ORDER BY date DESC, token
