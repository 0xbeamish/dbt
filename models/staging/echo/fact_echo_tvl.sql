{{
    config(
        materialized="table",
        snowflake_warehouse="APTOS_TVL_WH",
    )
}}

/*
Echo TVL (Aptos)
- Historical: DeFiLlama (protocol ID 5051) before cutover date
- Going forward: Native scraper with token price conversion
- Lending TVL = sum of available_liquidity (deposited amounts)
- Uses decimals from scraper data and symbol-based price matching
*/

WITH
    -- Get the earliest date from our scraper data
    scraper_start AS (
        SELECT MIN(DATE_TRUNC('day', snapshot_timestamp))::date AS cutover_date
        FROM {{ source('DLT_LANDING', 'raw_echo_lending_tvl_by_reserve') }}
    ),

    -- Historical data from DeFiLlama (before cutover)
    defillama_historical AS (
        SELECT
            date,
            tvl
        FROM {{ ref('fact_defillama_protocol_tvls') }}
        WHERE defillama_protocol_id = '5051'  -- Echo Lending
            AND date < (SELECT cutover_date FROM scraper_start)
    ),

    -- Raw scraper data (from cutover onward)
    -- Uses decimals column from our own data (not Flipside)
    raw_reserves AS (
        SELECT
            DATE_TRUNC('day', snapshot_timestamp)::date AS date,
            snapshot_timestamp,
            token_address,
            symbol,
            decimals,
            available_liquidity_raw,
            ROW_NUMBER() OVER (
                PARTITION BY DATE_TRUNC('day', snapshot_timestamp), token_address
                ORDER BY snapshot_timestamp DESC
            ) AS rn
        FROM {{ source('DLT_LANDING', 'raw_echo_lending_tvl_by_reserve') }}
    ),

    daily_reserves AS (
        SELECT *
        FROM raw_reserves
        WHERE rn = 1
    ),

    -- Token prices from Flipside by symbol
    -- We join by symbol since token addresses differ between Echo and Flipside
    symbol_prices AS (
        SELECT
            DATE_TRUNC('day', hour)::date AS date,
            symbol,
            AVG(price) AS price
        FROM {{ source('APTOS_FLIPSIDE_PRICE', 'ez_hourly_token_prices') }}
        WHERE symbol IN ('APT', 'USDC', 'USDT', 'ABTC', 'XBTC', 'WBTC')
        GROUP BY 1, 2
    ),

    -- Scraper TVL with USD conversion
    -- Handles derivative tokens: EAPT/TruAPT use APT price, ABTC/XBTC use BTC price
    scraper_tvl AS (
        SELECT
            r.date,
            SUM(
                (r.available_liquidity_raw / POWER(10, r.decimals))
                * COALESCE(
                    p.price,
                    CASE
                        WHEN r.symbol IN ('USDC', 'USDCn', 'USDT', 'USDTn') THEN 1.0
                        WHEN r.symbol IN ('EAPT', 'TruAPT') THEN apt_price.price
                        WHEN r.symbol IN ('ABTC', 'XBTC') THEN btc_price.price
                        ELSE 0
                    END
                )
            ) AS tvl
        FROM daily_reserves r
        LEFT JOIN symbol_prices p ON r.date = p.date AND r.symbol = p.symbol
        LEFT JOIN symbol_prices apt_price ON r.date = apt_price.date AND apt_price.symbol = 'APT'
        LEFT JOIN symbol_prices btc_price ON r.date = btc_price.date AND btc_price.symbol = 'ABTC'
        WHERE r.date >= (SELECT cutover_date FROM scraper_start)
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
