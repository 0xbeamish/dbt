{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        database="polymarket",
        schema="raw",
        unique_key="trade_id",
        incremental_strategy="merge",
    )
}}

WITH exchange_contracts AS (
    SELECT '0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e' AS address
    UNION ALL
    SELECT '0xc5d563a36ae78145c45a50134d48a1215220f80a'
),

taker_events AS (
    SELECT *
    FROM {{ ref("fact_polymarket_order_filled") }}
    WHERE LOWER(taker_address) IN (SELECT address FROM exchange_contracts)
    {% if is_incremental() %}
    AND fill_timestamp > (SELECT MAX(trade_timestamp) FROM {{ this }})
    {% endif %}
),

maker_metadata AS (
    SELECT DISTINCT
        transaction_hash,
        condition_id,
        question,
        description,
        outcome,
        market_slug,
        tags,
        winner
    FROM {{ ref("fact_polymarket_order_filled") }}
    WHERE maker_asset_id NOT IN ('0', '0x0')
      AND condition_id IS NOT NULL
    {% if is_incremental() %}
    AND fill_timestamp > (SELECT MAX(trade_timestamp) FROM {{ this }})
    {% endif %}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY transaction_hash
        ORDER BY fill_timestamp
    ) = 1
),

flipside_token_ids AS (
    SELECT
        decoded_log:orderHash::VARCHAR AS order_hash,
        CASE
            WHEN decoded_log:makerAssetId::VARCHAR = '0' THEN decoded_log:takerAssetId::VARCHAR
            ELSE decoded_log:makerAssetId::VARCHAR
        END AS token_id
    FROM {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE LOWER(contract_address) IN (
        LOWER('0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e'),
        LOWER('0xc5d563a36ae78145c45a50134d48a1215220f80a')
    )
    AND event_name = 'OrderFilled'
    AND LOWER(decoded_log:taker::VARCHAR) IN (SELECT address FROM exchange_contracts)
    {% if is_incremental() %}
    AND block_timestamp > (SELECT DATEADD('day', -1, MAX(trade_timestamp)) FROM {{ this }})
    {% endif %}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY decoded_log:orderHash::VARCHAR ORDER BY block_timestamp) = 1
)

SELECT
    t.order_id AS trade_id,
    t.fill_timestamp AS trade_timestamp,
    'polymarket' AS platform,
    COALESCE(t.condition_id, mm.condition_id, g.condition_id) AS market_id,
    COALESCE(t.question, mm.question, g.question) AS market_question,
    COALESCE(t.description, mm.description) AS market_description,
    CASE LOWER(COALESCE(g.category, COALESCE(t.tags, mm.tags)[0]::VARCHAR, 'Other'))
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
        ELSE COALESCE(g.category, COALESCE(t.tags, mm.tags)[0]::VARCHAR, 'Other')
    END AS category,
    COALESCE(t.outcome, mm.outcome) AS outcome,
    LOWER(COALESCE(t.outcome, mm.outcome)) AS side,
    CASE
        WHEN t.maker_asset_id IN ('0', '0x0')
        THEN t.maker_amount_filled / NULLIF(t.taker_amount_filled, 0)
        ELSE t.taker_amount_filled / NULLIF(t.maker_amount_filled, 0)
    END AS price,
    CASE
        WHEN t.maker_asset_id IN ('0', '0x0')
        THEN t.taker_amount_filled / 1e6
        ELSE t.maker_amount_filled / 1e6
    END AS num_contracts,
    CASE
        WHEN t.maker_asset_id IN ('0', '0x0')
        THEN t.taker_amount_filled / 1e6
        ELSE t.maker_amount_filled / 1e6
    END AS volume,
    t.fee / 1e6 AS fee_usd,
    t.transaction_hash AS tx_hash,
    t.maker_address,
    t.taker_address,
    COALESCE(t.market_slug, mm.market_slug) AS market_slug,
    COALESCE(t.tags, mm.tags) AS tags,
    COALESCE(t.winner, mm.winner) AS winner
FROM taker_events t
LEFT JOIN maker_metadata mm
    ON t.transaction_hash = mm.transaction_hash
    AND t.condition_id IS NULL
LEFT JOIN flipside_token_ids f
    ON t.order_hash = f.order_hash
LEFT JOIN {{ ref("fact_polymarket_gamma_token_lookup") }} g
    ON f.token_id = g.clob_token_id
QUALIFY ROW_NUMBER() OVER (PARTITION BY t.transaction_hash ORDER BY t.fill_timestamp) = 1
