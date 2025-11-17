{{
    config(
        materialized="table",
        snowflake_warehouse="KALSHI",
    )
}}


WITH daily_snapshots AS (
    SELECT
        DATE(
            TO_TIMESTAMP(
                FLOOR(_DLT_LOAD_ID)::number
            )
        ) AS date,
        CATEGORY,
        SERIES_TICKER,
        ACTIVE_MARKET_COUNT,
        ROW_NUMBER() OVER (
            PARTITION BY 
                DATE(TO_TIMESTAMP(FLOOR(_DLT_LOAD_ID)::number)),
                SERIES_TICKER
            ORDER BY TO_DOUBLE(_DLT_LOAD_ID) DESC
        ) AS rn
    FROM {{ source("DLT_LANDING", "kalshi_market_metadata") }}
    WHERE CATEGORY IS NOT NULL
)
SELECT 
    date,
    COALESCE(NULLIF(TRIM(CATEGORY), ''), 'Other')   AS category,
    SUM(ACTIVE_MARKET_COUNT) AS total_active_markets,
    COUNT(DISTINCT SERIES_TICKER) AS active_series_count
FROM daily_snapshots
WHERE rn = 1
GROUP BY date, category
ORDER BY date DESC, total_active_markets DESC