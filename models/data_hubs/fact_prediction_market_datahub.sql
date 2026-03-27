{{ config(materialized="table", snowflake_warehouse='KALSHI') }}

WITH seed_overrides AS (
    SELECT
        ticker_prefix,
        category AS override_category,
        sub_category
    FROM {{ ref('kalshi_series_ticker_category_overrides') }}
),
kalshi_markets AS (
    SELECT DISTINCT
        CONCAT(km.event_ticker, '|', 'kalshi') AS unique_id,
        km.series_ticker,
        km.series_title,
        km.event_ticker,
        NULL AS event_description,
        km.event_subtitle,
        km.event_title,
        COALESCE(
            s.override_category,
            NULLIF(TRIM(km.category), ''),
            'Other'
        ) AS category,
        km.total_series_volume,
        km.total_volume,
        km.total_market_count,
        km.active_market_count,
        km.is_trending,
        km.is_new,
        'kalshi' AS platform,
        km._dlt_id AS parent_market_id
    FROM {{ source("DLT_LANDING", "kalshi_market_metadata") }} km
    LEFT JOIN seed_overrides s
        ON km.series_ticker LIKE s.ticker_prefix || '%'
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY CONCAT(km.series_ticker, '|', km.event_ticker)
        ORDER BY km._dlt_load_id DESC, LENGTH(s.ticker_prefix) DESC NULLS LAST
    ) = 1
), polymarket_markets AS (
    SELECT 
        CONCAT(events[0]:ticker::VARCHAR, '|', 'polymarket') AS unique_id,
        NULL AS series_ticker,
        NULL AS series_title,
        events[0]:ticker::VARCHAR AS event_ticker,
        events[0]:description::VARCHAR AS event_description,
        NULL AS event_subtitle,
        events[0]:title::VARCHAR AS event_title,
        category,
        NULL AS total_series_volume,
        events[0]:volume::NUMBER AS total_volume,
        NULL AS total_market_count,
        NULL AS active_market_count,
        featured AS is_trending,
        new AS is_new,
        'polymarket' AS platform,
        events[0]:ticker::VARCHAR AS parent_market_id
    FROM {{ source("PROD_LANDING", "raw_polymarket_market_odds") }}
    WHERE events IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (PARTITION BY events[0]:ticker::VARCHAR ORDER BY TO_TIMESTAMP(extraction_timestamp, 'MM/DD/YYYY HH24:MI:SS') DESC) = 1
)
SELECT
    *
FROM kalshi_markets
UNION ALL
SELECT
    *
FROM polymarket_markets