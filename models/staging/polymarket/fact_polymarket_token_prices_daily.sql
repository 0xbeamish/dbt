{#
    Daily forward-filled token prices for Polymarket outcome tokens.
    Two notable design decisions (see PR description for full rationale):
    1. INNER JOIN gamma_token_lookup to upgrade lossy DOUBLE::VARCHAR token_id
       → precise 78-digit string, so downstream fact_polymarket_oi_by_market
       can join on fact_polymarket_positions.token_id without silent drops.
    2. Self-referential incremental: known_tokens read from {{ this }} so the
       token universe doesn't shrink under incremental schedules.
#}

{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        unique_key=["date", "clob_token_id"],
        incremental_strategy="delete+insert",
        incremental_predicates=["DBT_INTERNAL_DEST.date >= dateadd(day, -14, sysdate())"]
    )
}}

WITH

{% if is_incremental() %}
-- Existing token universe + last-known price, sourced from this table itself.
-- Avoids re-scanning fact_polygon_decoded_events (1.2B rows) on every incremental run.
known_tokens AS (
    SELECT
        clob_token_id,
        token_price AS last_known_price,
        date AS last_known_date
    FROM {{ this }}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY clob_token_id ORDER BY date DESC) = 1
),
{% endif %}

-- Raw SELL fills for the lookback window (full history on first refresh).
raw_fills AS (
    SELECT
        DATE(fill_timestamp) AS date,
        fill_timestamp,
        token_id AS lossy_token_id,
        maker_amount_filled AS maker_amount,
        taker_amount_filled AS taker_amount
    FROM {{ ref("fact_polymarket_order_filled") }}
    WHERE side = 'SELL'
        AND maker_amount_filled > 0
        AND fill_timestamp >= '2024-01-01'
        {% if is_incremental() %}
        AND fill_timestamp >= (SELECT DATEADD('day', -7, MAX(date)) FROM {{ this }})
        {% endif %}
),

-- Upgrade lossy DOUBLE::VARCHAR token_id → precise 78-digit string via gamma_token_lookup.
-- Tokens not in gamma are dropped. ~99.997% coverage observed; the dropped tail is
-- typically tokens for markets never registered in the gamma API feed.
gamma_token_lookup AS (
    SELECT
        TRY_TO_DOUBLE(clob_token_id)::VARCHAR AS token_id_lossy,
        clob_token_id
    FROM {{ ref("fact_polymarket_gamma_token_lookup") }}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY TRY_TO_DOUBLE(clob_token_id)::VARCHAR
        ORDER BY clob_token_id
    ) = 1
),

new_fills_precise AS (
    SELECT
        rf.date,
        rf.fill_timestamp,
        g.clob_token_id,
        rf.taker_amount / NULLIF(rf.maker_amount, 0) AS token_price
    FROM raw_fills rf
    INNER JOIN gamma_token_lookup g
        ON rf.lossy_token_id = g.token_id_lossy
),

-- One row per (date, token) for the lookback window: the most recent SELL fill of the day.
new_daily_last_trade AS (
    SELECT date, clob_token_id, token_price
    FROM new_fills_precise
    WHERE token_price BETWEEN 0 AND 1
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY date, clob_token_id ORDER BY fill_timestamp DESC
    ) = 1
),

-- Token universe to forward-fill across the date spine.
-- On first refresh: tokens that have at least one in-range SELL since 2024-01-01.
-- On incremental: existing known tokens (from {{ this }}) ∪ any newly-seen tokens in lookback.
-- Plus resolved tokens from market_metadata: tokens that never had a SELL on the order
-- book but whose market is closed with a determined winner. These get pinned to 1 (winner)
-- or 0 (loser) via the final CASE — without this branch, the INNER JOIN in
-- fact_polymarket_oi_by_market silently drops them and the daily OI undercounts by
-- ~$15-35M vs TVL (winning-side positions in low-liquidity resolved markets).
all_tokens AS (
    SELECT clob_token_id, MIN(first_date) AS first_date
    FROM (
        SELECT clob_token_id, MIN(date) AS first_date
        FROM new_daily_last_trade
        GROUP BY 1
        {% if is_incremental() %}
        UNION ALL
        -- Carry forward every token already in the table; first_date pinned to its
        -- last_known_date so this token participates in every new date spine row.
        SELECT clob_token_id, last_known_date AS first_date FROM known_tokens
        {% endif %}
        UNION ALL
        -- Resolved tokens that never traded on the order book. first_date = end_date
        -- so they enter the spine only from resolution onward (before resolution we have
        -- no price signal). Pre-2024-01-01 resolutions are dropped to match the order
        -- book window.
        SELECT
            token_id AS clob_token_id,
            end_date::DATE AS first_date
        FROM {{ ref("fact_polymarket_market_metadata") }}
        WHERE closed = TRUE
          AND winner IS NOT NULL
          AND end_date IS NOT NULL
          AND end_date >= '2024-01-01'
          AND end_date < to_date(sysdate())
          AND token_id IS NOT NULL
    )
    GROUP BY 1
),

-- Date spine: full history on first refresh, trailing 7 days on incremental.
date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2024-01-01'
      AND date < to_date(sysdate())
    {% if is_incremental() %}
      AND date >= (SELECT DATEADD('day', -7, MAX(date)) FROM {{ this }})
    {% endif %}
),

token_dates AS (
    SELECT d.date, t.clob_token_id
    FROM date_spine d
    INNER JOIN all_tokens t
        ON d.date >= t.first_date
),

-- Forward-fill priority:
--   1. New SELL price on this exact date (new_daily_last_trade)
--   2. Most recent new SELL price within the current run's date window (LAST_VALUE)
--   3. Last known price carried from {{ this }} (incremental only — full-refresh has
--      nothing to carry from, but step 2 covers the entire history then)
forward_filled AS (
    SELECT
        td.date,
        td.clob_token_id,
        {% if is_incremental() %}
        -- Incremental: forward-fill within window first, fall back to last_known_price.
        COALESCE(
            LAST_VALUE(ndlt.token_price IGNORE NULLS) OVER (
                PARTITION BY td.clob_token_id
                ORDER BY td.date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ),
            kt.last_known_price
        ) AS token_price
        {% else %}
        -- Full refresh: window covers full history, no fallback needed.
        LAST_VALUE(ndlt.token_price IGNORE NULLS) OVER (
            PARTITION BY td.clob_token_id
            ORDER BY td.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS token_price
        {% endif %}
    FROM token_dates td
    LEFT JOIN new_daily_last_trade ndlt
        ON td.date = ndlt.date AND td.clob_token_id = ndlt.clob_token_id
    {% if is_incremental() %}
    LEFT JOIN known_tokens kt
        ON td.clob_token_id = kt.clob_token_id
    {% endif %}
),

-- Dedupe market_metadata: it expands via LATERAL FLATTEN(tokens) producing one row
-- per (token_id, extraction_timestamp). Without this, the final LEFT JOIN fans out
-- and inserts duplicates (delete+insert won't catch them since unique_key isn't enforced).
meta_dedup AS (
    SELECT token_id, closed, winner, end_date
    FROM {{ ref("fact_polymarket_market_metadata") }}
    WHERE token_id IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY token_id ORDER BY extraction_timestamp DESC NULLS LAST
    ) = 1
)

-- Final: pin closed/resolved markets to their winning outcome (1 or 0) past end_date.
SELECT
    f.date,
    f.clob_token_id,
    CASE
        WHEN m.closed = TRUE
         AND m.winner IS NOT NULL
         AND m.end_date IS NOT NULL
         AND f.date >= m.end_date
            THEN IFF(m.winner, 1::FLOAT, 0::FLOAT)
        ELSE f.token_price
    END AS token_price
FROM forward_filled f
LEFT JOIN meta_dedup m
    ON f.clob_token_id = m.token_id
WHERE CASE
        WHEN m.closed = TRUE
         AND m.winner IS NOT NULL
         AND m.end_date IS NOT NULL
         AND f.date >= m.end_date
            THEN IFF(m.winner, 1::FLOAT, 0::FLOAT)
        ELSE f.token_price
    END IS NOT NULL
