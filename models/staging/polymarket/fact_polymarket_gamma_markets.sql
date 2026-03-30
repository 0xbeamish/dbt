{{ config(materialized="table", snowflake_warehouse="POLYMARKET") }}

WITH events AS (
    SELECT
        event_id,
        event_title,
        category,
        series_title,
        markets
    FROM {{ ref("fact_polymarket_gamma_events") }}
    WHERE markets IS NOT NULL
)

SELECT
    e.event_id,
    e.event_title,
    e.category,
    e.series_title,
    m.value:id::VARCHAR AS market_id,
    m.value:conditionId::VARCHAR AS condition_id,
    m.value:question::VARCHAR AS question,
    m.value:slug::VARCHAR AS market_slug,
    m.value:volume::FLOAT AS market_volume,
    m.value:outcomes::ARRAY AS outcomes,
    m.value:outcomePrices::VARCHAR AS outcome_prices,
    m.value:clobTokenIds::ARRAY AS clob_token_ids,
    m.value:active::BOOLEAN AS active,
    m.value:closed::BOOLEAN AS closed
FROM events e,
    LATERAL FLATTEN(input => e.markets) m
