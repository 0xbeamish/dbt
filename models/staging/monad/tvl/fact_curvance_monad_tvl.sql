{{
    config(
        materialized="incremental",
        snowflake_warehouse="MONAD",
        unique_key=["date", "market_address"],
    )
}}

/*
Curvance TVL on Monad
- Curvance is a lending protocol with cToken markets (ERC4626-style vaults)
- TVL = availableLiquidity (deposits - borrowed), NOT totalAssets (total deposits)

METHODOLOGY NOTE:
- We use balanceOf(underlying, cToken) which gives idle/available liquidity
- DeFiLlama uses the same approach for Curvance (sumTokens2 with balanceOf)
- totalAssets() includes borrowed amounts which would overcount TVL
- This is economically accurate: TVL = what depositors have that's actually idle

Data Source:
- Primary: PROD_LANDING.RAW_MONAD_CURVANCE_TVL (Dagster RPC scraper)
- Fallback: curvance_monad_tvl_seed.csv (static snapshot for historical data)

Pricing:
- Token prices from dim_coingecko_token_map joined with CoinGecko price feed

NOTE: Requires backfill with updated extractor that captures available_liquidity.
Old data only has total_assets (deposits), not available_liquidity (deposits - borrowed).
*/

WITH
-- Primary data source: Dagster RPC scraper (PROD_LANDING)
-- Data is stored as JSON arrays in SOURCE_JSON column, need to flatten
-- Schema (new): ctoken_address, ctoken_name, underlying_token, underlying_symbol, total_assets, available_liquidity, total_borrowed, tvl_native, decimals, date, block_number, protocol, chain
-- tvl_native = available_liquidity (deposits - borrowed) after extractor fix
prod_landing_data AS (
    SELECT
        d.value:"date"::DATE AS date,
        LOWER(d.value:"ctoken_address"::STRING) AS ctoken_address,
        LOWER(d.value:"underlying_token"::STRING) AS underlying_token,
        -- TVL = available_liquidity (deposits - borrowed)
        d.value:"tvl_native"::FLOAT AS total_assets_native
    FROM {{ source('PROD_LANDING', 'RAW_MONAD_CURVANCE_TVL') }} t,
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
        LOWER(ctoken_address) AS ctoken_address,
        LOWER(underlying_token) AS underlying_token,
        total_assets_native
    FROM {{ ref('curvance_monad_tvl_seed') }}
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
ctoken_tvl_data AS (
    -- PROD_LANDING data (preferred)
    SELECT
        date,
        ctoken_address,
        underlying_token,
        total_assets_native
    FROM prod_landing_data

    UNION ALL

    -- Seed data for dates not in PROD_LANDING
    -- Using LEFT JOIN ... WHERE NULL pattern for better query performance
    SELECT
        ds.date,
        s.ctoken_address,
        s.underlying_token,
        s.total_assets_native
    FROM date_spine ds
    CROSS JOIN seed_data s
    LEFT JOIN prod_landing_dates pld ON ds.date = pld.date
    WHERE pld.date IS NULL
),

-- Calculate TVL per cToken per date
daily_ctoken_tvl AS (
    SELECT
        c.date,
        c.ctoken_address AS market_address,
        c.underlying_token,
        c.total_assets_native,
        tm.coingecko_token_id,
        c.total_assets_native * COALESCE(cp.price, lp.latest_price, 0) AS tvl
    FROM ctoken_tvl_data c
    LEFT JOIN token_map tm ON c.underlying_token = tm.token_address
    LEFT JOIN coingecko_prices cp ON c.date = cp.date AND tm.coingecko_token_id = cp.coingecko_id
    LEFT JOIN latest_prices lp ON tm.coingecko_token_id = lp.coingecko_id
)

SELECT
    date,
    market_address,
    tvl,
    'curvance' AS protocol,
    'monad' AS chain
FROM daily_ctoken_tvl
WHERE tvl > 0
ORDER BY date DESC, tvl DESC
