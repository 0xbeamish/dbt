{{ config(materialized="table", snowflake_warehouse="POLYMARKET") }}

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
)

SELECT
    REPLACE(t.value::VARCHAR, '"', '') AS clob_token_id,
    r.condition_id,
    r.event_id,
    r.category,
    r.event_title,
    r.question
FROM raw_markets r,
    LATERAL FLATTEN(input => TRY_PARSE_JSON(r.raw_clob_tokens_str)) t
