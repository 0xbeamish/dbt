{{
    config(
        materialized="table",
        snowflake_warehouse="KALSHI",
    )
}}


WITH seed_overrides AS (
    SELECT
        ticker_prefix,
        category AS override_category,
        sub_category
    FROM {{ ref('kalshi_series_ticker_category_overrides') }}
),
daily_snapshots AS (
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
),
resolved_snapshots AS (
    SELECT
        ds.date,
        ds.SERIES_TICKER,
        ds.ACTIVE_MARKET_COUNT,
        COALESCE(
            NULLIF(TRIM(ds.CATEGORY), ''),
            s.override_category,
            'Other'
        ) AS category,
        s.sub_category
    FROM daily_snapshots ds
    LEFT JOIN seed_overrides s
        ON ds.SERIES_TICKER LIKE s.ticker_prefix || '%'
    WHERE ds.rn = 1
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY ds.date, ds.SERIES_TICKER
        ORDER BY LENGTH(s.ticker_prefix) DESC NULLS LAST
    ) = 1
)
SELECT
    date,
    category,
    SUM(ACTIVE_MARKET_COUNT) AS total_active_markets,
    COUNT(DISTINCT SERIES_TICKER) AS active_series_count
FROM resolved_snapshots
GROUP BY date, category
ORDER BY date DESC, total_active_markets DESC
