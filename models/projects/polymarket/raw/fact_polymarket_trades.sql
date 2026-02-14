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
    SELECT '0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e' AS address -- CTF
    UNION ALL
    SELECT '0xc5d563a36ae78145c45a50134d48a1215220f80a' -- Neg Risk CTF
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
)

SELECT
    t.order_id AS trade_id,
    t.fill_timestamp AS trade_timestamp,
    'polymarket' AS platform,
    COALESCE(t.condition_id, mm.condition_id) AS market_id,
    COALESCE(t.question, mm.question) AS market_question,
    COALESCE(t.description, mm.description) AS market_description,
    COALESCE(t.tags, mm.tags)[0]::VARCHAR AS category,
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
QUALIFY ROW_NUMBER() OVER (PARTITION BY t.transaction_hash ORDER BY t.fill_timestamp) = 1
