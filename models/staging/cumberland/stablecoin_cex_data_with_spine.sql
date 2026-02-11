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
    SELECT date
    FROM pc_dbt_db.prod.dim_date_spine
    {% if is_incremental() %}
        WHERE
            date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
            AND date <= CURRENT_DATE()
    {% else %}
        WHERE DATE >= DATEADD('day', -395, CURRENT_DATE())  -- 365 days + 30 days buffer for anchor dates up to 30 days in past
          AND DATE <= CURRENT_DATE()
    {% endif %}
)

, stablecoins AS (
    SELECT column1 AS symbol
    FROM VALUES ('usdc'), ('usdt'), ('pyusd'), ('ausd'), ('rlusd'), ('usd1')
)

, chains AS (
    SELECT column1 AS chain
    FROM
        VALUES ('ethereum')
        , ('solana')
        , ('sui')
        , ('avalanche')
        , ('polygon')
        , ('aptos')
        , ('arbitrum')
        , ('optimism')
)

-- Pull application ids + friendly_name from the dimension and filter explicitly
, apps AS (
    SELECT
        LOWER(artemis_application_id) AS artemis_application_id
        , LOWER(app_name) AS friendly_name
    FROM pc_dbt_db.prod.dim_all_apps_gold
    WHERE LOWER(artemis_application_id) IN (
        'binance', 'okx', 'bybit', 'gate_io', 'kraken'
        , 'coinbase', 'bitstamp', 'bitmex', 'bullish'
        , 'lmax', 'upbit'
        , 'bitfinex', 'cryptocom', 'gemini', 'deribit'
    )
)

-- Base aggregates with date filter pushed down to source
, base AS (
    SELECT
        date
        , LOWER(chain) AS chain
        , LOWER(symbol) AS symbol
        , LOWER(artemis_application_id) AS artemis_application_id
        , COUNT(*) AS rows_aggregated
        , COUNT(DISTINCT address) AS addresses
        , SUM(stablecoin_daily_txns) AS stablecoin_daily_txns
        , SUM(stablecoin_supply) AS stablecoin_supply
    FROM pc_dbt_db.prod.agg_daily_stablecoin_breakdown_with_labels
    WHERE
        {% if is_incremental() %}
            date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% else %}
        DATE >= DATEADD('day', -395, CURRENT_DATE())  -- 365 days + 30 days buffer for anchor dates up to 30 days in past
      {% endif %}
        AND date <= CURRENT_DATE()
        AND stablecoin_supply > 0 -- remove negative days with missing data
        AND LOWER(artemis_category_id) = 'cex'
        AND LOWER(symbol) IN (SELECT symbol FROM stablecoins)
        AND LOWER(chain) IN (SELECT chain FROM chains)
        AND LOWER(artemis_application_id) IN (
            SELECT artemis_application_id FROM apps
        )
    GROUP BY 1, 2, 3, 4
)

-- Cross product of all combinations with their friendly names
, all_combinations AS (
    SELECT
        ch.chain
        , s.symbol
        , a.artemis_application_id
        , a.friendly_name
    FROM chains AS ch
    CROSS JOIN stablecoins AS s
    CROSS JOIN apps AS a
)

-- Create spine: all date/combination pairs
, stablecoin_spine AS (
    SELECT
        c.date
        , ac.chain
        , ac.symbol
        , ac.artemis_application_id
        , ac.friendly_name
    FROM all_combinations AS ac
    CROSS JOIN calendar AS c
)

SELECT
    s.date
    , s.chain
    , s.symbol
    , s.artemis_application_id
    , s.friendly_name
    , COALESCE(b.rows_aggregated, 0) AS rows_aggregated
    , COALESCE(b.addresses, 0) AS addresses
    , COALESCE(b.stablecoin_daily_txns, 0) AS stablecoin_daily_txns
    , COALESCE(b.stablecoin_supply, 0) AS stablecoin_supply
FROM stablecoin_spine AS s
LEFT JOIN base AS b
    ON
        s.date = b.date
        AND s.chain = b.chain
        AND s.symbol = b.symbol
        AND s.artemis_application_id = b.artemis_application_id
