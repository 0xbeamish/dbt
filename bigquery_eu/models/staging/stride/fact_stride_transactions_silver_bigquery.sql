{{ config(materialized="incremental", unique_key="tx_hash", tags=["stride"]) }}

{% set max_timestamp = get_max_timestamp(this, 'block_timestamp') %}

WITH prices AS (
    SELECT date AS date, shifted_token_price_usd AS price
    FROM {{ source("INJECTIVE", "coingecko_daily_prices") }}
    WHERE coingecko_id = 'stride'
),

transactions AS (
    SELECT
        tx_hash,
        MAX(block_timestamp) AS block_timestamp,
        DATE(MAX(block_timestamp)) AS raw_date,
        MAX(CASE
            WHEN event_type = 'tx' THEN JSON_EXTRACT_SCALAR(event_attributes, '$.fee_payer')
            WHEN event_type = 'message' THEN JSON_EXTRACT_SCALAR(event_attributes, '$.sender')
        END) AS from_address,
        SAFE_DIVIDE(
            MAX(CASE
                WHEN event_type = 'tx' THEN SAFE_CAST(REGEXP_REPLACE(JSON_EXTRACT_SCALAR(event_attributes, '$.fee'), 'ustrd', '') AS FLOAT64)
            END),
            1e6
        ) AS tx_fee
    FROM {{ source("STRIDE_NUMIA", "stride_message_events") }}
    WHERE tx_hash NOT IN (SELECT tx_id FROM {{ ref("stride_failed_transactions") }})
    {% if is_incremental() %}
        AND block_timestamp >= TIMESTAMP_SUB('{{ max_timestamp }}', INTERVAL 5 DAY)
    {% endif %}
    GROUP BY tx_hash
)

SELECT
    t.tx_hash,
    t.block_timestamp,
    t.raw_date,
    t.from_address,
    t.tx_fee,
    CASE WHEN p.price IS NULL THEN NULL ELSE SAFE_MULTIPLY(t.tx_fee, p.price) END AS gas_usd,
    'stride' AS chain,
    NULL AS user_type,
    NULL AS address_life_span,
    NULL AS cur_total_txns,
    NULL AS cur_distinct_to_address_count,
    NULL AS probability,
    NULL AS engagement_type,
    NULL AS balance_usd,
    NULL AS native_token_balance,
    NULL AS stablecoin_balance
FROM transactions t
LEFT JOIN prices p ON t.raw_date = p.date