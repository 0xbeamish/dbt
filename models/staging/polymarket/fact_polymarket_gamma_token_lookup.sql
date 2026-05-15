{{ config(materialized="table", snowflake_warehouse="POLYMARKET") }}

-- Primary source: the Gamma events API feed. Captures live/recent markets with full
-- event metadata (category, event_id, event_title) — these power the by-category
-- and by-event aggregations downstream.
WITH raw_markets AS (
    SELECT
        e.event_id,
        e.event_title,
        e.category,
        m.value:conditionId::VARCHAR AS condition_id,
        m.value:question::VARCHAR AS question,
        m.value:clobTokenIds::VARCHAR AS raw_clob_tokens_str
    FROM {{ ref("fact_polymarket_gamma_events") }} e,
        LATERAL FLATTEN(input => e.markets) m
    WHERE e.markets IS NOT NULL
      AND m.value:clobTokenIds IS NOT NULL
),

gamma_tokens AS (
    SELECT
        REPLACE(t.value::VARCHAR, '"', '') AS clob_token_id,
        r.condition_id,
        r.event_id,
        r.category,
        r.event_title,
        r.question
    FROM raw_markets r,
        LATERAL FLATTEN(input => TRY_PARSE_JSON(r.raw_clob_tokens_str)) t
),

-- Fallback source: tokens present in fact_polymarket_market_metadata but missing from
-- the Gamma events feed. The Gamma feed misses ~328K historical / illiquid / archived
-- tokens that nonetheless hold real user balances. Including them here lets the
-- INNER JOIN in fact_polymarket_oi_by_market pick them up so resolved-market
-- winning-side positions stop being silently dropped (~$15-30M OI/TVL gap).
-- Category/event_id/event_title are unknown for these — the downstream category
-- CASE coalesces NULL to 'Other'.
metadata_only_tokens AS (
    SELECT
        m.token_id AS clob_token_id,
        ANY_VALUE(m.condition_id) AS condition_id,
        NULL::VARCHAR AS event_id,
        NULL::VARCHAR AS category,
        NULL::VARCHAR AS event_title,
        ANY_VALUE(m.question) AS question
    FROM {{ ref("fact_polymarket_market_metadata") }} m
    LEFT JOIN gamma_tokens g
        ON m.token_id = g.clob_token_id
    WHERE m.token_id IS NOT NULL
      AND m.token_id <> ''
      AND g.clob_token_id IS NULL
    GROUP BY m.token_id
)

SELECT * FROM gamma_tokens
UNION ALL
SELECT * FROM metadata_only_tokens
