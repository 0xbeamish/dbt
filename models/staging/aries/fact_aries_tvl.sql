{{
    config(
        materialized="table",
        snowflake_warehouse="APTOS_TVL_WH",
    )
}}

/*
Aries Markets TVL (Aptos)
- Historical: DeFiLlama (protocol ID 2228) before cutover date
- Going forward: Native scraper with token price conversion
- Lending TVL = sum of deposited assets
*/

WITH
    -- Get the earliest date from our scraper data
    scraper_start AS (
        SELECT MIN(DATE_TRUNC('day', snapshot_timestamp))::date AS cutover_date
        FROM {{ source('DLT_LANDING', 'raw_aries_tvl_by_asset') }}
    ),

    -- Historical data from DeFiLlama (before cutover)
    defillama_historical AS (
        SELECT
            date,
            tvl
        FROM {{ ref('fact_defillama_protocol_tvls') }}
        WHERE defillama_protocol_id = '2228'  -- Aries Markets
            AND date < (SELECT cutover_date FROM scraper_start)
    ),

    -- Raw scraper data (from cutover onward)
    raw_assets AS (
        SELECT
            DATE_TRUNC('day', snapshot_timestamp)::date AS date,
            snapshot_timestamp,
            asset_type,
            coin_type AS token_address,
            value_raw,
            -- Extract symbol from wrapper types for price matching
            CASE
                WHEN coin_type LIKE '%::WrappedUSDT' THEN 'USDT'
                WHEN coin_type LIKE '%::WrappedUSDC' THEN 'USDC'
                WHEN coin_type LIKE '%::WrappedSUSDe' THEN 'SUSDE'
                WHEN coin_type LIKE '%::WrappedWBTC' THEN 'WBTC'
                WHEN coin_type LIKE '%::WrappedXBTC' THEN 'XBTC'
                WHEN coin_type LIKE '%::WrappedWETH' THEN 'WETH'
                WHEN coin_type LIKE '%::WrappedAPT' THEN 'APT'
                ELSE NULL
            END AS wrapper_symbol,
            -- Decimals for wrapped stablecoins (6) vs other assets (8)
            CASE
                WHEN coin_type LIKE '%::WrappedUSDT' OR coin_type LIKE '%::WrappedUSDC'
                     OR coin_type LIKE '%::WrappedSUSDe' THEN 6
                ELSE 8
            END AS wrapper_decimals,
            ROW_NUMBER() OVER (
                PARTITION BY DATE_TRUNC('day', snapshot_timestamp), asset_type, coin_type
                ORDER BY snapshot_timestamp DESC
            ) AS rn
        FROM {{ source('DLT_LANDING', 'raw_aries_tvl_by_asset') }}
    ),

    daily_assets AS (
        SELECT *
        FROM raw_assets
        WHERE rn = 1
    ),

    -- Token metadata for decimals
    token_decimals AS (
        SELECT DISTINCT
            LOWER(token_address) AS token_address,
            decimals
        FROM {{ source('APTOS_FLIPSIDE_PRICE', 'ez_hourly_token_prices') }}
        WHERE decimals IS NOT NULL
    ),

    -- Token prices from Flipside (by address)
    prices AS (
        SELECT
            DATE_TRUNC('day', hour)::date AS date,
            LOWER(token_address) AS token_address,
            AVG(price) AS price
        FROM {{ source('APTOS_FLIPSIDE_PRICE', 'ez_hourly_token_prices') }}
        GROUP BY 1, 2
    ),

    -- Token prices from Flipside (by symbol for wrappers)
    symbol_prices AS (
        SELECT
            DATE_TRUNC('day', hour)::date AS date,
            symbol,
            AVG(price) AS price
        FROM {{ source('APTOS_FLIPSIDE_PRICE', 'ez_hourly_token_prices') }}
        WHERE symbol IN ('USDT', 'USDC', 'SUSDE', 'WBTC', 'XBTC', 'WETH', 'APT')
        GROUP BY 1, 2
    ),

    -- Scraper TVL with USD conversion
    scraper_tvl AS (
        SELECT
            a.date,
            SUM(
                (a.value_raw / POWER(10,
                    CASE
                        WHEN a.wrapper_symbol IS NOT NULL THEN a.wrapper_decimals
                        ELSE COALESCE(d.decimals, 8)
                    END
                )) * COALESCE(
                    -- First try wrapper symbol price
                    sp.price,
                    -- Then try direct token address price
                    p.price,
                    0
                )
            ) AS tvl
        FROM daily_assets a
        LEFT JOIN token_decimals d ON LOWER(a.token_address) = d.token_address
        LEFT JOIN prices p ON a.date = p.date AND LOWER(a.token_address) = p.token_address
        LEFT JOIN symbol_prices sp ON a.date = sp.date AND a.wrapper_symbol = sp.symbol
        WHERE a.date >= (SELECT cutover_date FROM scraper_start)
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
