{{
    config(
        materialized="incremental",
        snowflake_warehouse="MONAD",
        unique_key=["date", "pool_address"],
    )
}}

/*
Gearbox TVL on Monad
- Gearbox V3 pools are ERC4626 vaults
- TVL = availableLiquidity (deposits - borrowed), NOT expectedLiquidity (total deposits)

METHODOLOGY NOTE:
- We use pool available_liquidity only, NOT Credit Account collateral
- DeFiLlama includes Credit Account assets which makes their TVL ~2x higher
- Our approach avoids double-counting: when users borrow from pools into Credit Accounts,
  counting both pool TVL and Credit Account assets would count borrowed funds twice
- This is economically accurate: TVL = what depositors have that's actually idle

Data Source:
- Primary: PROD_LANDING.RAW_MONAD_GEARBOX_TVL (Dagster RPC scraper)
- Fallback: gearbox_monad_tvl_seed.csv (static snapshot for historical data)

Pricing:
- Token prices from dim_coingecko_token_map joined with CoinGecko price feed
*/

WITH
-- Primary data source: Dagster RPC scraper (PROD_LANDING)
-- Data is stored as JSON arrays in SOURCE_JSON column, need to flatten
-- Schema: pool_address, underlying_token, underlying_symbol, expected_liquidity, available_liquidity, total_borrowed, tvl_native, decimals, date, block_number, protocol, chain
-- tvl_native = available_liquidity (deposits - borrowed) after extractor fix
prod_landing_data AS (
    SELECT
        d.value:"date"::DATE AS date,
        LOWER(d.value:"pool_address"::STRING) AS pool_address,
        LOWER(d.value:"underlying_token"::STRING) AS underlying_token,
        -- TVL = available_liquidity (deposits - borrowed)
        d.value:"tvl_native"::FLOAT AS total_assets_native
    FROM {{ source('PROD_LANDING', 'RAW_MONAD_GEARBOX_TVL') }} t,
         LATERAL FLATTEN(input => TRY_PARSE_JSON(t.SOURCE_JSON)) d
    WHERE d.value:"date" IS NOT NULL
    {% if is_incremental() %}
        AND d.value:"date"::DATE >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

-- Fallback data source: Seed file (static snapshot)
-- Used for dates before Dagster scraper was deployed
seed_data AS (
    SELECT
        LOWER(pool_address) AS pool_address,
        LOWER(underlying_token) AS underlying_token,
        total_assets_native
    FROM {{ ref('gearbox_monad_tvl_seed') }}
),

-- Token to CoinGecko mapping
token_map AS (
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

-- Get latest price for each token (fallback for missing dates)
latest_prices AS (
    SELECT
        coingecko_id,
        MAX_BY(price, date) AS latest_price
    FROM coingecko_prices
    GROUP BY 1
),

-- Date spine for seed data fallback only
-- Note: This date constraint ONLY applies to seed data fallback, NOT to PROD_LANDING data.
-- PROD_LANDING data (from Dagster backfill) is used directly with its own dates.
-- The seed snapshot is from 2026-01-21, so we don't create phantom TVL before that date.
-- Once PROD_LANDING is backfilled, seed data won't be used at all.
date_spine AS (
    SELECT DISTINCT date
    FROM coingecko_prices
    WHERE coingecko_id = 'wrapped-monad'
        AND date >= '2026-01-21'  -- Seed snapshot date (only affects fallback)
        AND date < CURRENT_DATE
),

-- Dates covered by PROD_LANDING
prod_landing_dates AS (
    SELECT DISTINCT date FROM prod_landing_data
),

-- For dates with PROD_LANDING data, use that; otherwise use seed
pool_tvl_data AS (
    -- PROD_LANDING data (preferred)
    SELECT
        date,
        pool_address,
        underlying_token,
        total_assets_native
    FROM prod_landing_data

    UNION ALL

    -- Seed data for dates not in PROD_LANDING
    -- Using LEFT JOIN ... WHERE NULL pattern for better query performance
    SELECT
        ds.date,
        s.pool_address,
        s.underlying_token,
        s.total_assets_native
    FROM date_spine ds
    CROSS JOIN seed_data s
    LEFT JOIN prod_landing_dates pld ON ds.date = pld.date
    WHERE pld.date IS NULL
),

-- Calculate TVL per pool per date
daily_pool_tvl AS (
    SELECT
        p.date,
        p.pool_address,
        p.underlying_token,
        p.total_assets_native,
        tm.coingecko_token_id,
        p.total_assets_native * COALESCE(cp.price, lp.latest_price, 0) AS tvl
    FROM pool_tvl_data p
    LEFT JOIN token_map tm ON p.underlying_token = tm.token_address
    LEFT JOIN coingecko_prices cp ON p.date = cp.date AND tm.coingecko_token_id = cp.coingecko_id
    LEFT JOIN latest_prices lp ON tm.coingecko_token_id = lp.coingecko_id
),

-- Output pool-level data (consistent with Curvance pattern)
final AS (
    SELECT
        date,
        pool_address,
        tvl,
        'gearbox' AS protocol,
        'monad' AS chain
    FROM daily_pool_tvl
    WHERE tvl > 0
)

SELECT *
FROM final
ORDER BY date DESC, tvl DESC
