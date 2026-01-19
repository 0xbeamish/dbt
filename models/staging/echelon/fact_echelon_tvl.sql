{{
    config(
        materialized="table",
        snowflake_warehouse="APTOS_TVL_WH",
    )
}}

/*
Echelon Market TVL (Aptos)
- Historical: DeFiLlama (protocol ID 4367) before cutover date
- Going forward: Native scraper with token price conversion
- Uses asset_mantissa from scraper for decimals
- Uses symbol-based price matching since token addresses differ from Flipside
*/

WITH
    -- Get the earliest date from our scraper data
    scraper_start AS (
        SELECT MIN(DATE_TRUNC('day', snapshot_timestamp))::date AS cutover_date
        FROM {{ source('DLT_LANDING', 'raw_echelon_tvl_by_market') }}
    ),

    -- Historical data from DeFiLlama (before cutover)
    defillama_historical AS (
        SELECT
            date,
            tvl
        FROM {{ ref('fact_defillama_protocol_tvls') }}
        WHERE defillama_protocol_id = '4367'  -- Echelon Market
            AND date < (SELECT cutover_date FROM scraper_start)
    ),

    -- Raw scraper data (from cutover onward)
    raw_markets AS (
        SELECT
            DATE_TRUNC('day', snapshot_timestamp)::date AS date,
            snapshot_timestamp,
            market_address,
            asset_name,
            type_name AS token_address,
            total_cash_raw,
            asset_mantissa,
            -- Extract symbol from asset_name or token_address
            -- Note: Many Echelon assets are APT LSTs that should use APT price
            CASE
                -- APT and APT derivatives (LSTs) - all use APT price
                WHEN LOWER(asset_name) LIKE '%aptos coin%' OR LOWER(asset_name) LIKE '%aptos%apt%'
                     OR LOWER(type_name) LIKE '%::aptoscoin%' THEN 'APT'
                WHEN LOWER(asset_name) LIKE '%staked%apt%' OR LOWER(asset_name) LIKE '%stapt%'
                     OR LOWER(asset_name) LIKE '%truapt%' OR LOWER(asset_name) LIKE '%goblin%apt%'
                     OR LOWER(asset_name) LIKE '%amnis%' OR LOWER(asset_name) LIKE '%thala%apt%'
                     OR LOWER(type_name) LIKE '%stapt%' OR LOWER(type_name) LIKE '%stakedapt%' THEN 'APT'
                WHEN LOWER(asset_name) = 'kofi apt' OR LOWER(asset_name) LIKE '%kofi%apt%'
                     OR LOWER(asset_name) LIKE '%staked kofi%' THEN 'APT'
                -- Stablecoins (fallback to $1)
                WHEN LOWER(asset_name) = 'usdc' OR LOWER(asset_name) LIKE '%usd coin%'
                     OR LOWER(type_name) LIKE '%::usdc%' OR LOWER(type_name) LIKE '%usdc%' THEN 'STABLE'
                WHEN LOWER(asset_name) = 'usdt' OR LOWER(asset_name) LIKE '%tether%'
                     OR LOWER(type_name) LIKE '%::usdt%' OR LOWER(type_name) LIKE '%usdt%' THEN 'STABLE'
                WHEN LOWER(asset_name) LIKE '%usde%' OR LOWER(asset_name) LIKE '%staked usde%'
                     OR LOWER(asset_name) LIKE '%world liberty%' THEN 'STABLE'
                -- ETH derivatives - all use ETH price
                WHEN LOWER(asset_name) LIKE '%wrapped ether%' OR LOWER(asset_name) LIKE '%weth%'
                     OR LOWER(type_name) LIKE '%::weth%' OR LOWER(type_name) LIKE '%weth%' THEN 'WETH'
                WHEN LOWER(asset_name) LIKE '%stakestone ether%' THEN 'WETH'
                -- BTC derivatives - all use BTC price
                WHEN LOWER(asset_name) LIKE '%wrapped btc%' OR LOWER(asset_name) LIKE '%wbtc%'
                     OR LOWER(type_name) LIKE '%::wbtc%' OR LOWER(type_name) LIKE '%wbtc%' THEN 'BTC'
                WHEN LOWER(asset_name) LIKE '%abtc%' OR LOWER(type_name) LIKE '%::abtc%' THEN 'BTC'
                WHEN LOWER(asset_name) LIKE '%stakestone bitcoin%' OR LOWER(asset_name) LIKE '%okx%btc%' THEN 'BTC'
                -- Other tokens
                WHEN LOWER(asset_name) LIKE '%move dollar%' OR LOWER(type_name) LIKE '%mod_coin%' THEN 'MOD'
                WHEN LOWER(asset_name) = 'thala token' OR LOWER(type_name) LIKE '%thl_coin%' THEN 'THL'
                WHEN LOWER(asset_name) LIKE '%pancake%' OR LOWER(type_name) LIKE '%cakeoft%' THEN 'CAKE'
                ELSE NULL
            END AS symbol,
            ROW_NUMBER() OVER (
                PARTITION BY DATE_TRUNC('day', snapshot_timestamp), market_address
                ORDER BY snapshot_timestamp DESC
            ) AS rn
        FROM {{ source('DLT_LANDING', 'raw_echelon_tvl_by_market') }}
    ),

    daily_markets AS (
        SELECT *
        FROM raw_markets
        WHERE rn = 1
    ),

    -- Token prices from Flipside by symbol
    symbol_prices AS (
        SELECT
            DATE_TRUNC('day', hour)::date AS date,
            symbol,
            AVG(price) AS price
        FROM {{ source('APTOS_FLIPSIDE_PRICE', 'ez_hourly_token_prices') }}
        WHERE symbol IN ('APT', 'WETH', 'WBTC', 'MOD', 'THL', 'CAKE')
        GROUP BY 1, 2
    ),

    -- Scraper TVL with USD conversion
    -- Note: asset_mantissa IS the decimal factor (e.g., 1e8), not the power
    scraper_tvl AS (
        SELECT
            m.date,
            SUM(
                (m.total_cash_raw::FLOAT / m.asset_mantissa::FLOAT)
                * CASE
                    -- Stablecoins use $1
                    WHEN m.symbol = 'STABLE' THEN 1.0
                    -- APT and APT LSTs use APT price
                    WHEN m.symbol = 'APT' THEN COALESCE(apt_price.price, 0)
                    -- ETH derivatives use ETH price
                    WHEN m.symbol = 'WETH' THEN COALESCE(eth_price.price, 0)
                    -- BTC derivatives use BTC price
                    WHEN m.symbol = 'BTC' THEN COALESCE(btc_price.price, 0)
                    -- Other tokens use their own price or 0
                    ELSE COALESCE(p.price, 0)
                END
            ) AS tvl
        FROM daily_markets m
        LEFT JOIN symbol_prices p ON m.date = p.date AND m.symbol = p.symbol
        LEFT JOIN symbol_prices apt_price ON m.date = apt_price.date AND apt_price.symbol = 'APT'
        LEFT JOIN symbol_prices btc_price ON m.date = btc_price.date AND btc_price.symbol = 'WBTC'
        LEFT JOIN symbol_prices eth_price ON m.date = eth_price.date AND eth_price.symbol = 'WETH'
        WHERE m.date >= (SELECT cutover_date FROM scraper_start)
        GROUP BY 1
    ),

    -- Combined TVL
    combined AS (
        SELECT date, tvl FROM defillama_historical
        UNION ALL
        SELECT date, tvl FROM scraper_tvl
    )

SELECT
    date,
    tvl
FROM combined
WHERE date < CURRENT_DATE()
ORDER BY date
