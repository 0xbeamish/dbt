{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET",
    )
}}

WITH raw_trades AS (
    SELECT
        TRY_TO_TIMESTAMP_TZ(TRANSACTION_TIME)::DATE AS date,
        LAST_QUANTITY,
        LAST_PRICE
    FROM {{ source("PROD_LANDING", "raw_polymarket_us_time_and_sales") }}
    WHERE LAST_QUANTITY > 0
),

daily_trades AS (
    SELECT
        date,
        SUM(LAST_QUANTITY) AS volume,
        COUNT(*) AS txns,
        SUM(
            CASE
                WHEN LAST_PRICE > 0 AND LAST_PRICE < 1 AND date >= '2026-04-03'
                THEN ROUND(0.05 * LAST_QUANTITY * LAST_PRICE * (1 - LAST_PRICE), 2)
                ELSE 0
            END
        ) AS fees
    FROM raw_trades
    GROUP BY 1
),

daily_oi AS (
    SELECT
        TO_DATE(TRADE_DATE) AS date,
        SUM(TRY_TO_DOUBLE(OPEN_INTEREST)) AS open_interest
    FROM {{ source("POLYMARKET_US_EOD", "raw_polymarket_us_daily_market_report") }}
    WHERE TRY_TO_DOUBLE(OPEN_INTEREST) IS NOT NULL
        AND EXTRACTION_TIMESTAMP = (
            SELECT MAX(EXTRACTION_TIMESTAMP)
            FROM {{ source("POLYMARKET_US_EOD", "raw_polymarket_us_daily_market_report") }}
        )
    GROUP BY 1
),

date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2026-02-01'
        AND date < TO_DATE(SYSDATE())
)

SELECT
    date_spine.date,
    daily_trades.volume,
    daily_trades.txns,
    daily_trades.fees,
    daily_oi.open_interest
FROM date_spine
LEFT JOIN daily_trades USING (date)
LEFT JOIN daily_oi USING (date)
