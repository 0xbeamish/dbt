{{ config(materialized="table", snowflake_warehouse='KALSHI') }}

WITH kalshi_markets AS (
    SELECT DISTINCT
        CONCAT(event_ticker, '|', 'kalshi') AS unique_id,
        series_ticker,
        series_title,
        event_ticker,
        NULL AS event_description,
        event_subtitle,
        event_title,
        category,
        total_series_volume,
        total_volume,
        total_market_count,
        active_market_count,
        is_trending,
        is_new,
        'kalshi' AS platform,
        _dlt_id AS parent_market_id
    FROM {{ source("DLT_LANDING", "kalshi_market_metadata") }}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY CONCAT(series_ticker, '|', event_ticker) ORDER BY _dlt_load_id DESC) = 1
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