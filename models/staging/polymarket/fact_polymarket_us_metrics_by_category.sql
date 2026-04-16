{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET",
    )
}}

{% set category_case %}
    CASE
        WHEN SPLIT_PART(LOWER(SYMBOL), '-', 1) = 'paccc' THEN 'Politics'
        WHEN SPLIT_PART(LOWER(SYMBOL), '-', 2) = 'ush' THEN 'Politics'
        WHEN SPLIT_PART(LOWER(SYMBOL), '-', 2) IN (
            'nba', 'cbb', 'wcbb', 'cfb', 'nfl', 'mlb', 'nhl',
            'atp', 'wta', 'ufc', 'epl', 'ucl', 'mls',
            'lal', 'bun', 'sea', 'masters', 'pga',
            'f1', 'golf', 'boxing', 'soccer'
        ) THEN 'Sports'
        ELSE 'Other'
    END
{% endset %}

WITH daily_trades AS (
    SELECT
        TRY_TO_TIMESTAMP_TZ(TRANSACTION_TIME)::DATE AS date,
        {{ category_case }} AS category,
        SUM(LAST_QUANTITY) AS spot_volume,
        COUNT(*) AS spot_txns,
        SUM(
            CASE
                WHEN LAST_PRICE > 0 AND LAST_PRICE < 1
                    AND TRY_TO_TIMESTAMP_TZ(TRANSACTION_TIME)::DATE >= '2026-04-03'
                THEN ROUND(0.05 * LAST_QUANTITY * LAST_PRICE * (1 - LAST_PRICE), 2)
                ELSE 0
            END
        ) AS fees
    FROM {{ source("PROD_LANDING", "raw_polymarket_us_time_and_sales") }}
    WHERE LAST_QUANTITY > 0
    GROUP BY 1, 2
),

daily_oi AS (
    SELECT
        TO_DATE(TRADE_DATE) AS date,
        {{ category_case }} AS category,
        SUM(TRY_TO_DOUBLE(OPEN_INTEREST)) AS open_interest
    FROM {{ source("POLYMARKET_US_EOD", "raw_polymarket_us_daily_market_report") }}
    WHERE TRY_TO_DOUBLE(OPEN_INTEREST) IS NOT NULL
        AND EXTRACTION_TIMESTAMP = (
            SELECT MAX(EXTRACTION_TIMESTAMP)
            FROM {{ source("POLYMARKET_US_EOD", "raw_polymarket_us_daily_market_report") }}
        )
    GROUP BY 1, 2
)

SELECT
    COALESCE(t.date, o.date) AS date,
    COALESCE(t.category, o.category) AS category,
    t.spot_volume,
    t.spot_txns,
    t.fees,
    o.open_interest
FROM daily_trades t
FULL OUTER JOIN daily_oi o ON t.date = o.date AND t.category = o.category
