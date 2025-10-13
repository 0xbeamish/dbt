{{ config(materialized="table", snowflake_warehouse='KALSHI') }}

SELECT DISTINCT
    ticker AS unique_id,
    ticker,
    yes_subtitle,
    no_subtitle,
    yes_bid,
    yes_ask,
    last_price,
    price_delta,
    close_ts,
    expected_expiration_ts,
    open_ts,
    result,
    'kalshi' AS platform
FROM {{ source("DLT_LANDING", "kalshi_market_metadata__markets") }}