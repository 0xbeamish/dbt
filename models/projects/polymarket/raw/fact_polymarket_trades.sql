{{
    config(
        meta={"share_view_name": "fact_polymarket_trades"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        unique_key="trade_id",
        incremental_strategy="delete+insert",
        incremental_predicates=["DBT_INTERNAL_DEST.trade_timestamp >= dateadd(day, -14, sysdate())"],
    )
}}

WITH taker_events AS (
    SELECT *
    FROM {{ ref("fact_polymarket_order_filled") }}
    WHERE taker_address IN (
        '0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e',  -- CTF Exchange v1
        '0xc5d563a36ae78145c45a50134d48a1215220f80a',  -- NegRisk CTF Exchange v1
        '0xe111180000d2663c0091e4f400237545b87b996b',  -- CTF Exchange v2
        '0xe2222d279d744050d28e00520010520000310f59'   -- NegRisk CTF Exchange v2
    )
    {% if is_incremental() %}
    -- Dynamic lookback so multi-day gaps catch up; the wider sysdate-based
    -- incremental_predicate in config handles the DELETE side without duplicates.
    AND fill_timestamp >= (SELECT DATEADD('day', -3, MAX(trade_timestamp)) FROM {{ this }})
    {% endif %}
),

token_metadata AS (
    SELECT
        TRY_TO_DOUBLE(token_id)::VARCHAR AS token_id_lossy,
        condition_id,
        question,
        description,
        outcome,
        market_slug,
        tags,
        winner
    FROM {{ ref("fact_polymarket_market_metadata") }}
    WHERE token_id IS NOT NULL AND token_id != ''
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY TRY_TO_DOUBLE(token_id)::VARCHAR
        ORDER BY extraction_timestamp DESC
    ) = 1
),

gamma_token_lookup AS (
    SELECT
        TRY_TO_DOUBLE(clob_token_id)::VARCHAR AS token_id_lossy,
        condition_id,
        event_id,
        category,
        event_title,
        question
    FROM {{ ref("fact_polymarket_gamma_token_lookup") }}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY TRY_TO_DOUBLE(clob_token_id)::VARCHAR
        ORDER BY clob_token_id
    ) = 1
)

SELECT
    t.order_id AS trade_id,
    t.fill_timestamp AS trade_timestamp,
    'polymarket' AS platform,
    COALESCE(t.condition_id, tm.condition_id, g.condition_id) AS market_id,
    COALESCE(t.question, tm.question, g.question) AS market_question,
    COALESCE(t.description, tm.description) AS market_description,
    CASE LOWER(COALESCE(g.category, COALESCE(t.tags, tm.tags)[0]::VARCHAR, 'Other'))
        WHEN 'weather' THEN 'Climate and Weather'
        WHEN 'climate' THEN 'Climate and Weather'
        WHEN 'climate and weather' THEN 'Climate and Weather'
        WHEN 'business' THEN 'Companies'
        WHEN 'companies' THEN 'Companies'
        WHEN 'earnings' THEN 'Companies'
        WHEN 'crypto' THEN 'Crypto'
        WHEN 'bitcoin' THEN 'Crypto'
        WHEN 'crypto prices' THEN 'Crypto'
        WHEN 'nfts' THEN 'Crypto'
        WHEN 'blockchain' THEN 'Crypto'
        WHEN 'airdrops' THEN 'Crypto'
        WHEN 'memecoins' THEN 'Crypto'
        WHEN 'economy' THEN 'Economics'
        WHEN 'economic policy' THEN 'Economics'
        WHEN 'finance' THEN 'Economics'
        WHEN 'economics' THEN 'Economics'
        WHEN 'jobs' THEN 'Economics'
        WHEN 'inflation' THEN 'Economics'
        WHEN 'fed rates' THEN 'Economics'
        WHEN 'education' THEN 'Education'
        WHEN 'elections' THEN 'Elections'
        WHEN 'global elections' THEN 'Elections'
        WHEN 'usa election' THEN 'Elections'
        WHEN 'entertainment' THEN 'Entertainment'
        WHEN 'culture' THEN 'Entertainment'
        WHEN 'pop-culture' THEN 'Entertainment'
        WHEN 'esports' THEN 'Entertainment'
        WHEN 'celebrities' THEN 'Entertainment'
        WHEN 'youtube' THEN 'Entertainment'
        WHEN 'music' THEN 'Entertainment'
        WHEN 'movies' THEN 'Entertainment'
        WHEN 'chess' THEN 'Entertainment'
        WHEN 'video games' THEN 'Entertainment'
        WHEN 'tweet markets' THEN 'Entertainment'
        WHEN 'awards' THEN 'Entertainment'
        WHEN 'mrbeast' THEN 'Entertainment'
        WHEN 'box office' THEN 'Entertainment'
        WHEN 'twitter' THEN 'Entertainment'
        WHEN 'financials' THEN 'Financials'
        WHEN 'ipo' THEN 'Financials'
        WHEN 'stock market' THEN 'Financials'
        WHEN 'health' THEN 'Health'
        WHEN 'medicine' THEN 'Health'
        WHEN 'politics' THEN 'Politics'
        WHEN 'trump' THEN 'Politics'
        WHEN 'biden' THEN 'Politics'
        WHEN 'geopolitics' THEN 'Politics'
        WHEN 'nyc mayor' THEN 'Politics'
        WHEN 'us politics' THEN 'Politics'
        WHEN 'u.s. politics' THEN 'Politics'
        WHEN 'us-current-affairs' THEN 'Politics'
        WHEN 'gaza' THEN 'Politics'
        WHEN 'russia' THEN 'Politics'
        WHEN 'ukraine' THEN 'Politics'
        WHEN 'israel' THEN 'Politics'
        WHEN 'iran' THEN 'Politics'
        WHEN 'trump trials' THEN 'Politics'
        WHEN 'science' THEN 'Science and Technology'
        WHEN 'technology' THEN 'Science and Technology'
        WHEN 'science and technology' THEN 'Science and Technology'
        WHEN 'tech' THEN 'Science and Technology'
        WHEN 'ai' THEN 'Science and Technology'
        WHEN 'openai' THEN 'Science and Technology'
        WHEN 'spacex' THEN 'Science and Technology'
        WHEN 'elon musk' THEN 'Science and Technology'
        WHEN 'social media' THEN 'Social'
        WHEN 'social' THEN 'Social'
        WHEN 'sports' THEN 'Sports'
        WHEN 'nba' THEN 'Sports'
        WHEN 'nfl' THEN 'Sports'
        WHEN 'mlb' THEN 'Sports'
        WHEN 'soccer' THEN 'Sports'
        WHEN 'la liga' THEN 'Sports'
        WHEN 'champions league' THEN 'Sports'
        WHEN 'cfb' THEN 'Sports'
        WHEN 'f1' THEN 'Sports'
        WHEN 'golf' THEN 'Sports'
        WHEN 'boxing' THEN 'Sports'
        WHEN 'world' THEN 'World'
        WHEN 'geology' THEN 'World'
        WHEN 'religion' THEN 'World'
        WHEN 'pope' THEN 'World'
        WHEN 'eu' THEN 'World'
        WHEN 'uk' THEN 'World'
        WHEN 'transportation' THEN 'Other'
        WHEN 'autonomous vehicles' THEN 'Other'
        WHEN 'travel' THEN 'Other'
        WHEN 'hide from new' THEN 'Other'
        WHEN '-' THEN 'Other'
        WHEN 'all' THEN 'Other'
        WHEN 'other' THEN 'Other'
        ELSE COALESCE(g.category, COALESCE(t.tags, tm.tags)[0]::VARCHAR, 'Other')
    END AS category,
    COALESCE(t.outcome, tm.outcome) AS outcome,
    LOWER(COALESCE(t.outcome, tm.outcome)) AS side,
    -- price = USDC per outcome token
    CASE
        WHEN t.side = 'BUY'
        THEN t.maker_amount_filled / NULLIF(t.taker_amount_filled, 0)
        ELSE t.taker_amount_filled / NULLIF(t.maker_amount_filled, 0)
    END AS price,
    -- num_contracts = outcome token count, 1e6 scale
    CASE
        WHEN t.side = 'BUY'
        THEN t.taker_amount_filled / 1e6
        ELSE t.maker_amount_filled / 1e6
    END AS num_contracts,
    -- volume is intentionally identical to num_contracts. Polymarket's existing
    -- aggregations treat "volume" as notional contract count (≈ max payout, since
    -- each outcome share pays $0 or $1), not USDC dollars exchanged. Keep the
    -- duplicate column for downstream schema compatibility with the prior table.
    CASE
        WHEN t.side = 'BUY'
        THEN t.taker_amount_filled / 1e6
        ELSE t.maker_amount_filled / 1e6
    END AS volume,
    t.fee / 1e6 AS fee_usd,
    t.transaction_hash AS tx_hash,
    t.maker_address,
    t.taker_address,
    COALESCE(t.market_slug, tm.market_slug) AS market_slug,
    COALESCE(t.tags, tm.tags) AS tags,
    COALESCE(t.winner, tm.winner) AS winner
FROM taker_events t
LEFT JOIN token_metadata tm
    ON t.token_id = tm.token_id_lossy
LEFT JOIN gamma_token_lookup g
    ON t.token_id = g.token_id_lossy
QUALIFY ROW_NUMBER() OVER (PARTITION BY t.transaction_hash ORDER BY t.fill_timestamp) = 1
