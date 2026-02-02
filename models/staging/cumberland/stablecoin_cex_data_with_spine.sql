{{
    config(
        materialized="incremental",
        database="OUTPUT",
        schema="CUMBERLAND",
        snowflake_warehouse="CUMBERLAND",
        incremental_strategy="merge",
        unique_key=["date", "chain", "symbol", "artemis_application_id"]
    )
}}

-- NOTE: This model uses direct table references (e.g., PC_DBT_DB.PROD.*) instead of ref() statements
-- to intentionally avoid creating dependencies in dbt's dependency graph. This allows the model
-- to run independently without waiting for upstream models.

WITH calendar AS (
    SELECT DATE
    FROM PC_DBT_DB.PROD.DIM_DATE_SPINE
    {% if is_incremental() %}
        WHERE DATE >= (SELECT DATEADD('day', -3, MAX(DATE)) FROM {{ this }})
          AND DATE <= CURRENT_DATE()
    {% else %}
        WHERE DATE >= DATEADD('day', -395, CURRENT_DATE())  -- 365 days + 30 days buffer for anchor dates up to 30 days in past
          AND DATE <= CURRENT_DATE()
    {% endif %}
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

-- Base aggregates with date filter pushed down to source
base AS (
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
    WHERE
      {% if is_incremental() %}
        DATE >= (SELECT DATEADD('day', -3, MAX(DATE)) FROM {{ this }})
      {% else %}
        DATE >= DATEADD('day', -395, CURRENT_DATE())  -- 365 days + 30 days buffer for anchor dates up to 30 days in past
      {% endif %}
      AND DATE <= CURRENT_DATE()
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

-- Create spine: all date/combination pairs
stablecoin_spine AS (
    SELECT
        c.DATE,
        ac.CHAIN,
        ac.SYMBOL,
        ac.ARTEMIS_APPLICATION_ID,
        ac.FRIENDLY_NAME
    FROM all_combinations ac
    CROSS JOIN calendar c
)

SELECT
    s.DATE,
    s.CHAIN,
    s.SYMBOL,
    s.ARTEMIS_APPLICATION_ID,
    s.FRIENDLY_NAME,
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
