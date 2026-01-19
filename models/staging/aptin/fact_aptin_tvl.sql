{{
    config(
        materialized="table",
        snowflake_warehouse="APTOS_TVL_WH",
    )
}}

/*
Aptin Finance TVL (Aptos)
- Historical: DeFiLlama (protocol ID 3705 for V2, 2368 for V1) before cutover date
- Going forward: Native scraper with token price conversion
- Lending TVL = supply_value - borrow_value (matches DefiLlama methodology)
*/

WITH
    -- Get the earliest date from our scraper data
    scraper_start AS (
        SELECT MIN(DATE_TRUNC('day', snapshot_timestamp))::date AS cutover_date
        FROM {{ source('DLT_LANDING', 'raw_aptin_tvl_by_pool') }}
    ),

    -- Historical data from DeFiLlama (V1 + V2 combined)
    defillama_historical AS (
        SELECT
            date,
            SUM(tvl) AS tvl
        FROM {{ ref('fact_defillama_protocol_tvls') }}
        WHERE defillama_protocol_id IN ('3705', '2368')  -- Aptin V2 and V1
            AND date < (SELECT cutover_date FROM scraper_start)
        GROUP BY 1
    ),

    -- Raw scraper data (from cutover onward)
    -- Partition by date, coin_type, AND account to keep both V1 and V2 pools
    raw_pools AS (
        SELECT
            DATE_TRUNC('day', snapshot_timestamp)::date AS date,
            snapshot_timestamp,
            coin_type AS token_address,
            coin_name,
            supply_value_raw,
            borrow_value_raw,
            account,
            contract_version,
            ROW_NUMBER() OVER (
                PARTITION BY DATE_TRUNC('day', snapshot_timestamp), coin_type, account
                ORDER BY snapshot_timestamp DESC
            ) AS rn
        FROM {{ source('DLT_LANDING', 'raw_aptin_tvl_by_pool') }}
    ),

    daily_pools AS (
        SELECT *
        FROM raw_pools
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

    -- Token prices from Flipside
    prices AS (
        SELECT
            DATE_TRUNC('day', hour)::date AS date,
            LOWER(token_address) AS token_address,
            AVG(price) AS price
        FROM {{ source('APTOS_FLIPSIDE_PRICE', 'ez_hourly_token_prices') }}
        GROUP BY 1, 2
    ),

    -- Scraper TVL with USD conversion (supply - borrow to match DefiLlama)
    scraper_tvl AS (
        SELECT
            p.date,
            SUM(
                ((p.supply_value_raw - p.borrow_value_raw) / POWER(10, COALESCE(d.decimals, 8))) * COALESCE(pr.price, 0)
            ) AS tvl
        FROM daily_pools p
        LEFT JOIN token_decimals d ON LOWER(p.token_address) = d.token_address
        LEFT JOIN prices pr ON p.date = pr.date AND LOWER(p.token_address) = pr.token_address
        WHERE p.date >= (SELECT cutover_date FROM scraper_start)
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
