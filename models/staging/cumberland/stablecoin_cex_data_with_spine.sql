{{
    config(
        materialized="table",
        database="OUTPUT",
        schema="CUMBERLAND",
        snowflake_warehouse="ANALYTICS_XL"
    )
}}

-- NOTE: This model uses direct table references (e.g., PC_DBT_DB.PROD.*) instead of ref() statements
-- to intentionally avoid creating dependencies in dbt's dependency graph. This allows the model
-- to run independently without waiting for upstream models.

-- Enhanced spine query: dates start from first occurrence per exchange+chain+symbol combination
-- This ensures percentile calculations only include dates where each combination actually existed
-- and avoids padding zeros for pre-existence periods

WITH calendar AS (
    SELECT DATE
    FROM PC_DBT_DB.PROD.DIM_DATE_SPINE
    WHERE DATE >= DATEADD('day', -395, CURRENT_DATE())  -- 365 days + 30 days buffer for anchor dates up to 30 days in past
    AND DATE <= CURRENT_DATE()
),

stablecoins AS (
    SELECT COLUMN1 AS SYMBOL
    FROM VALUES ('usdc'), ('usdt'), ('pyusd'), ('ausd'), ('rlusd'), ('usd1')
),

chains AS (
    SELECT COLUMN1 AS CHAIN
    FROM VALUES ('ethereum'), ('solana'), ('sui'), ('avalanche'), ('polygon'), ('aptos')
),

-- Pull application ids + friendly_name from the dimension and filter explicitly
apps AS (
    SELECT
        LOWER(ARTEMIS_APPLICATION_ID)  AS ARTEMIS_APPLICATION_ID,
        LOWER(APP_NAME)   AS FRIENDLY_NAME
    FROM PC_DBT_DB.PROD.DIM_ALL_APPS_GOLD
    WHERE LOWER(ARTEMIS_APPLICATION_ID) IN (
        'binance','okx','bybit','gate_io','kraken',
        'coinbase','bitstamp','bitmex','bullish',
        'lmax','upbit',
        'bitfinex','cryptocom','gemini','deribit'
    )
),

-- Base aggregates (need all historical data to find first occurrences)
base_all AS (
    SELECT
        DATE,
        LOWER(CHAIN) AS CHAIN,
        LOWER(SYMBOL) AS SYMBOL,
        LOWER(ARTEMIS_APPLICATION_ID) AS ARTEMIS_APPLICATION_ID,
        COUNT(*) AS ROWS_AGGREGATED,
        COUNT(DISTINCT ADDRESS) AS ADDRESSES,
        SUM(STABLECOIN_DAILY_TXNS) AS STABLECOIN_DAILY_TXNS,
        SUM(STABLECOIN_SUPPLY)     AS STABLECOIN_SUPPLY
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS
    WHERE DATE >= DATEADD('day', -395, CURRENT_DATE())  -- 365 days + 30 days buffer for anchor dates up to 30 days in past
      AND STABLECOIN_SUPPLY > 0 -- remove negative days with missing data
      AND LOWER(ARTEMIS_CATEGORY_ID) = 'cex'
      AND LOWER(SYMBOL) IN ('usdc','usdt','pyusd','ausd','rlusd','usd1')
      AND LOWER(CHAIN) IN ('ethereum','solana','sui','avalanche','polygon','aptos')
      AND LOWER(ARTEMIS_APPLICATION_ID) IN (
          'binance','okx','bybit','gate_io','kraken','coinbase','bitstamp',
          'bitmex','bullish','lmax','upbit',
          'bitfinex','cryptocom','gemini','deribit'
      )
    GROUP BY 1, 2, 3, 4
),

-- Find first occurrence date for each exchange+chain+symbol combination
first_occurrence AS (
    SELECT
        CHAIN,
        SYMBOL,
        ARTEMIS_APPLICATION_ID,
        MIN(DATE) AS FIRST_DATE
    FROM base_all
    GROUP BY 1, 2, 3
),

-- Cross product of all combinations with their friendly names
all_combinations AS (
    SELECT
        ch.CHAIN,
        s.SYMBOL,
        a.ARTEMIS_APPLICATION_ID,
        a.FRIENDLY_NAME
    FROM chains ch
    CROSS JOIN stablecoins s
    CROSS JOIN apps a
),

-- Create spine: only dates >= first occurrence for each combination
-- Join combinations with first occurrence dates, then join with calendar
stablecoin_spine AS (
    SELECT
        c.DATE,
        ac.CHAIN,
        ac.SYMBOL,
        ac.ARTEMIS_APPLICATION_ID,
        ac.FRIENDLY_NAME
    FROM all_combinations ac
    INNER JOIN first_occurrence fo
        ON ac.CHAIN = fo.CHAIN
       AND ac.SYMBOL = fo.SYMBOL
       AND ac.ARTEMIS_APPLICATION_ID = fo.ARTEMIS_APPLICATION_ID
    CROSS JOIN calendar c
    WHERE c.DATE >= fo.FIRST_DATE  -- Only include dates from first occurrence onward
      AND c.DATE <= CURRENT_DATE()
),

-- Base aggregates for the full 365-day period (all data needed for on-the-fly calculations)
-- No date filtering here - we need all 365 days for percentile/trend/utilization calculations
base AS (
    SELECT
        DATE,
        CHAIN,
        SYMBOL,
        ARTEMIS_APPLICATION_ID,
        ROWS_AGGREGATED,
        ADDRESSES,
        STABLECOIN_DAILY_TXNS,
        STABLECOIN_SUPPLY
    FROM base_all
    -- No WHERE clause - return all 365 days for on-the-fly calculations
)

SELECT
    s.DATE,
    s.CHAIN,
    s.SYMBOL,
    s.ARTEMIS_APPLICATION_ID,
    s.FRIENDLY_NAME,  -- authoritative from the dimension
    COALESCE(b.ROWS_AGGREGATED, 0)        AS ROWS_AGGREGATED,
    COALESCE(b.ADDRESSES, 0)              AS ADDRESSES,
    COALESCE(b.STABLECOIN_DAILY_TXNS, 0)  AS STABLECOIN_DAILY_TXNS,
    COALESCE(b.STABLECOIN_SUPPLY, 0)      AS STABLECOIN_SUPPLY
FROM stablecoin_spine s
LEFT JOIN base b
    ON s.DATE = b.DATE
   AND s.CHAIN = b.CHAIN
   AND s.SYMBOL = b.SYMBOL
   AND s.ARTEMIS_APPLICATION_ID = b.ARTEMIS_APPLICATION_ID
ORDER BY s.FRIENDLY_NAME, s.CHAIN, s.SYMBOL, s.DATE
