{{ config(materialized="table", snowflake_warehouse='KALSHI') }}

SELECT DISTINCT
    CONCAT(series_ticker, '|', event_ticker) AS unique_id,
    series_ticker,
    series_title,
    event_ticker,
    event_subtitle,
    event_title,
    category,
    total_series_volume,
    total_volume,
    total_market_count,
    active_market_count,
    is_trending,
    is_new,
    is_closing,
    is_price_delta,
    'kalshi' AS platform
FROM {{ source("DLT_LANDING", "kalshi_market_metadata") }}