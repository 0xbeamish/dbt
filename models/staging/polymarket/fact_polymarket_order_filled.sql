{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        unique_key=["transaction_hash", "event_index"],
        incremental_strategy="delete+insert",
        incremental_predicates=[
            "DBT_INTERNAL_DEST.fill_timestamp >= dateadd(day, -14, sysdate())"
        ]
    )
}}

WITH raw_fills AS (
    SELECT
        block_number,
        block_timestamp,
        transaction_hash,
        event_index,
        contract_address,
        decoded_log,
        CASE
            WHEN contract_address IN (
                '0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e',
                '0xc5d563a36ae78145c45a50134d48a1215220f80a'
            ) THEN 'v1'
            WHEN contract_address IN (
                '0xe111180000d2663c0091e4f400237545b87b996b',
                '0xe2222d279d744050d28e00520010520000310f59'
            ) THEN 'v2'
            ELSE NULL  -- unreachable given the WHERE clause, kept for static-analysis clarity
        END AS version
    FROM {{ ref("fact_polygon_decoded_events") }}
    WHERE event_name = 'OrderFilled'
        AND decoded_log_status = TRUE
        AND (
            -- v1 contracts: CTF Exchange + NegRisk CTF Exchange
            (contract_address IN (
                '0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e',
                '0xc5d563a36ae78145c45a50134d48a1215220f80a'
            ) AND block_timestamp >= '2024-01-01')
            OR
            -- v2 contracts: CTF Exchange v2 + NegRisk CTF Exchange v2
            (contract_address IN (
                '0xe111180000d2663c0091e4f400237545b87b996b',
                '0xe2222d279d744050d28e00520010520000310f59'
            ) AND block_timestamp >= '2026-04-28')
        )
        {% if is_incremental() %}
        -- Dynamic MAX-based lookback so a multi-day gap auto-catches up.
        -- The wider sysdate-based predicate in config handles the DELETE side safely.
        AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(fill_timestamp)) FROM {{ this }})
        {% endif %}
),

normalized AS (
    SELECT
        block_number,
        block_timestamp AS fill_timestamp,
        transaction_hash,
        event_index,
        contract_address,
        version,
        decoded_log:orderHash::VARCHAR AS order_hash,
        transaction_hash || '_' || decoded_log:orderHash::VARCHAR AS order_id,
        LOWER(decoded_log:maker::VARCHAR) AS maker_address,
        LOWER(decoded_log:taker::VARCHAR) AS taker_address,
        decoded_log:makerAmountFilled::FLOAT AS maker_amount_filled,
        decoded_log:takerAmountFilled::FLOAT AS taker_amount_filled,
        decoded_log:fee::FLOAT AS fee,

        -- Side: synthesized for v1 (BUY when maker offers USDC), explicit enum for v2
        CASE
            WHEN version = 'v1' THEN
                CASE WHEN decoded_log:makerAssetId::DOUBLE::VARCHAR = '0' THEN 'BUY' ELSE 'SELL' END
            WHEN version = 'v2' THEN
                CASE WHEN decoded_log:side::NUMBER = 0 THEN 'BUY' ELSE 'SELL' END
        END AS side,

        -- Normalized token_id (the outcome-token side of the trade).
        -- INTENTIONALLY LOSSY: ::DOUBLE::VARCHAR truncates the 78-digit uint256 to ~15
        -- significant digits. The Artemis decoder UDF stores uint256 values as DOUBLE
        -- inside the JSON, so the source can't produce more precision than this anyway.
        -- We normalize to DOUBLE::VARCHAR everywhere downstream so joins are consistent
        -- (both sides of every gamma/metadata join cast through the same DOUBLE form).
        -- Verified zero collisions across the 2.02M-row gamma_token_lookup. The precise
        -- 78-digit form is reconstructed at output where needed (e.g. token_prices_daily
        -- INNER JOINs gamma to upgrade lossy → precise).
        CASE
            WHEN version = 'v1' THEN
                CASE
                    WHEN decoded_log:makerAssetId::DOUBLE::VARCHAR = '0'
                        THEN decoded_log:takerAssetId::DOUBLE::VARCHAR
                    ELSE decoded_log:makerAssetId::DOUBLE::VARCHAR
                END
            WHEN version = 'v2' THEN decoded_log:tokenId::DOUBLE::VARCHAR
        END AS token_id,

        -- Legacy fields (preserved for v1 backward compat; NULL for v2)
        CASE WHEN version = 'v1' THEN decoded_log:makerAssetId::DOUBLE::VARCHAR END AS maker_asset_id,
        CASE WHEN version = 'v1' THEN decoded_log:takerAssetId::DOUBLE::VARCHAR END AS taker_asset_id,

        -- v2-only fields
        CASE WHEN version = 'v2' THEN decoded_log:builder::VARCHAR END AS builder,
        CASE WHEN version = 'v2' THEN decoded_log:metadata::VARCHAR END AS metadata
    FROM raw_fills
),

market_metadata AS (
    SELECT
        TRY_TO_DOUBLE(token_id)::VARCHAR AS token_id_lossy,
        condition_id,
        question,
        description,
        outcome,
        market_slug,
        tags,
        winner,
        accepting_orders
    FROM {{ ref("fact_polymarket_market_metadata") }}
    WHERE token_id IS NOT NULL AND token_id != ''
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY TRY_TO_DOUBLE(token_id)::VARCHAR
        ORDER BY extraction_timestamp DESC
    ) = 1
)

SELECT
    n.order_id,
    n.transaction_hash,
    n.order_hash,
    n.event_index,
    n.block_number,
    n.fill_timestamp,
    n.contract_address,
    n.version,
    n.maker_address,
    n.taker_address,
    n.maker_amount_filled,
    n.taker_amount_filled,
    n.fee,
    n.side,
    n.token_id,
    n.maker_asset_id,
    n.taker_asset_id,
    n.builder,
    n.metadata,
    m.condition_id,
    m.question,
    m.description,
    m.outcome,
    m.market_slug,
    m.tags,
    m.winner,
    m.accepting_orders
FROM normalized n
LEFT JOIN market_metadata m
    ON n.token_id = m.token_id_lossy
