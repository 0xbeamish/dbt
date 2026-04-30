{{ config(materialized="table", snowflake_warehouse='POLYMARKET') }}

WITH market_metadata AS (
    SELECT 
        * EXCLUDE(tokens, tags, extraction_timestamp),
        f.value::VARIANT AS token,
        tags::ARRAY AS tags,
        TO_TIMESTAMP_NTZ(extraction_timestamp) AS extraction_timestamp,
    FROM {{ source("PROD_LANDING", "raw_polymarket_market_metadata") }},
    LATERAL FLATTEN (input => tokens::ARRAY) f
)
SELECT 
    condition_id,
    question_id,
    question,
    description,
    market_slug,
    TO_DATE(TO_TIMESTAMP_NTZ(end_date_iso)) AS end_date,
    token:outcome::VARCHAR AS outcome,
    -- Ensure that we don't lose precision
    token:price::NUMBER(38, 5) AS price,
    token:token_id::VARCHAR AS token_id,
    token:winner::BOOLEAN AS winner,
    tags,
    enable_order_book,
    active,
    closed,
    archived,
    accepting_orders,
    accepting_order_timestamp,
    minimum_order_size,
    minimum_tick_size
    game_start_time,
    seconds_delay,
    fpmm,
    maker_base_fee,
    taker_base_fee,
    notifications_enabled,
    neg_risk,
    neg_risk_market_id,
    neg_risk_request_id,
    icon,
    image,
    is_50_50_outcome,
    seq,
    rewards::VARIANT:max_spread::DECIMAL AS max_spread,
    rewards::VARIANT:min_size::INTEGER AS min_size,
    extraction_timestamp
FROM market_metadata