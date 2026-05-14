{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="X402",
        cluster_by=["date"],
        on_schema_change="append_new_columns"
    )
}}

-- x402 transactions on XRP Ledger.
--
-- XRPL doesn't use AuthorizationUsed events (not EVM); x402 traffic is
-- identified by SourceTag = 804681468 per T54's xrpl-scheme docs:
--   https://xrpl-x402.t54.ai/docs
--
-- T54.ai is the only XRPL x402 facilitator (per x402.org/ecosystem). T54
-- doesn't appear on-chain — they relay buyer-signed presigned Payment
-- blobs. So:
--   * facilitator_address: synthetic constant 'xrpl_source_tag_804681468'
--     (mirrors the dim_x402_manual_facilitators seed entry for ripple)
--   * facilitator_name: 't54' (resolved via join to dim_x402_facilitators)
--   * buyer_address: the Account field (the payer who signed)
--   * seller_address: the Destination field (from EXTRA_TRANSACTION_FIELDS)
--   * Amount: XRP (string of drops, divide by 1e6) OR IOU (JSON object
--     with currency+issuer+value)
--
-- XRP native amount: we read `delivered_amount` (the actual delivered
-- amount per XRPL transaction metadata) rather than `Amount` (the
-- requested amount). For non-partial Payment txns these are equal; for
-- partial payments (tfPartialPayment flag set) delivered_amount is the
-- correct semantic — Amount would over-state by the undelivered portion.
-- Verified against RAW.RIPPLE.FACT_TRANSACTIONS for source_tag=804681468:
-- 100% of XRP x402 txns have delivered_amount populated; 0 divergent
-- partial payments observed. Sticking with delivered_amount keeps the
-- semantic correct if a partial payment ever appears.
--
-- Token symbol resolution for IOUs: XRPL currency codes >3 chars use
-- 40-char hex encoding. RLUSD's hex is `524C555344000000…` and Circle's
-- USDC IOU on XRPL (if/when deployed) follows the same pattern. We decode
-- the leading non-zero bytes to ASCII for the symbol.
--
-- Pricing: XRP daily price via int_x402_token_prices_ripple (which
-- wraps GOLD.COINGECKO_TOKEN_PRICES.DAILY_TOKEN_PRICES_BY_ID for
-- coingecko_id='ripple'). The intermediate exists so this fact model
-- doesn't touch the CoinGecko source directly — same pattern as the
-- other 7 chains. RLUSD and USDC are $1-pegged stablecoins (hardcoded).

WITH x402_payments AS (
    SELECT
        DATE(datetime) AS date
        , transaction_hash AS tx_hash
        -- event_index hardcoded to 0: XRPL Payment txns are single-event by
        -- protocol spec (one Account → one Destination). The dedup
        -- QUALIFY at the bottom partitions by (tx_hash, event_index)
        -- purely defensively, mirroring the EVM models' shape.
        , 0 AS event_index
        , 'ripple' AS chain
        , 'xrpl_source_tag_804681468' AS facilitator_address
        , account AS buyer_address
        , extra_transaction_fields:Destination::STRING AS seller_address
        , extra_transaction_fields:Amount AS amount_field
        , delivered_amount AS delivered_amount_str
    FROM {{ source('RAW_RIPPLE', 'FACT_TRANSACTIONS') }}
    WHERE source_tag = 804681468
        AND success = TRUE
        AND transaction_type = 'Payment'
        AND extra_transaction_fields:Destination IS NOT NULL
        {% if is_incremental() %}
        AND datetime >= DATEADD('day', -3, CURRENT_TIMESTAMP())
        {% endif %}
)

, with_token AS (
    SELECT
        date
        , tx_hash
        , event_index
        , chain
        , facilitator_address
        , buyer_address
        , seller_address
        , CASE
            -- IOU payment: Amount is a JSON object with issuer + currency + value
            WHEN amount_field IS NOT NULL AND TYPEOF(amount_field) = 'OBJECT'
                THEN amount_field:issuer::STRING
            ELSE NULL  -- XRP payment has no issuer
          END AS token_address
        , CASE
            -- XRP: delivered_amount is a string of drops
            WHEN amount_field IS NULL OR TYPEOF(amount_field) != 'OBJECT'
                THEN 'XRP'
            -- IOU with hex-encoded currency (>3 chars): decode leading bytes
            -- to ASCII. e.g. '524C555344000000000000000000000000000000' → 'RLUSD'
            WHEN LENGTH(amount_field:currency::STRING) = 40
                THEN RTRIM(
                    TO_VARCHAR(
                        TRY_TO_BINARY(amount_field:currency::STRING, 'HEX'),
                        'UTF-8'
                    ),
                    CHR(0)
                )
            -- IOU with 3-char ASCII currency (USD, EUR, etc.)
            ELSE amount_field:currency::STRING
          END AS token_symbol
        , CASE
            -- IOU amount in JSON object (decimal token units, stored as string in VARIANT)
            WHEN amount_field IS NOT NULL AND TYPEOF(amount_field) = 'OBJECT'
                THEN TRY_TO_DOUBLE(amount_field:value::STRING)
            -- XRP in drops (1 XRP = 1,000,000 drops). delivered_amount can be
            -- VARIANT (sometimes string, sometimes object on partial payments);
            -- cast to STRING first to satisfy TRY_TO_DOUBLE signature.
            ELSE TRY_TO_DOUBLE(delivered_amount_str::STRING) / 1000000.0
          END AS amount_native
    FROM x402_payments
)

SELECT
    w.date
    , w.tx_hash
    , w.event_index
    , w.chain
    , w.facilitator_address
    , COALESCE(f.facilitator_name, 'other') AS facilitator_name
    , w.buyer_address
    , w.seller_address
    , w.token_address
    , w.token_symbol
    , CASE
        -- Stablecoins peg to $1
        WHEN UPPER(w.token_symbol) IN ('RLUSD', 'USDC') THEN w.amount_native
        -- XRP: multiply native amount by daily price. If the price join
        -- misses (gap in CoinGecko data), amount_usd is NULL — consistent
        -- with the "unknown IOU" branch and distinguishable from a true
        -- zero. Downstream filters (amount_usd > 0) treat NULL the same
        -- as 0, so behavior is preserved.
        WHEN w.token_symbol = 'XRP' THEN w.amount_native * p.xrp_usd
        -- Unknown IOU: skip pricing
        ELSE NULL
      END AS amount_usd
FROM with_token w
LEFT JOIN {{ ref('dim_x402_facilitators') }} f
    ON LOWER(f.facilitator_address) = LOWER(w.facilitator_address)
    AND f.chain = w.chain
LEFT JOIN {{ ref('int_x402_token_prices_ripple') }} p
    ON p.price_date = w.date
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY w.tx_hash, w.event_index
    ORDER BY w.date DESC
) = 1
