{{ config(materialized="incremental", unique_key="tx_id", tags=["stride"]) }}

{% set max_timestamp = get_max_timestamp(this, 'block_timestamp') %}

WITH prices AS (
    SELECT date AS date, shifted_token_price_usd AS price
    FROM {{ source("INJECTIVE", "coingecko_daily_prices") }}
    WHERE coingecko_id = 'stride'
),

failed_transactions AS (
    SELECT
        block_height,
        tx_id,
        tx_index,
        gas_used,
        gas_wanted,
        DATE(DATE_TRUNC(ingestion_timestamp, DAY)) AS date
    FROM {{ source("STRIDE_NUMIA", "stride_transactions") }}
    WHERE
        (
            REGEXP_CONTAINS(tx_log_message, '^failed to execute message')
            OR REGEXP_CONTAINS(tx_log_message, '^out of gas')
        )
        {% if is_incremental() %}
            AND ingestion_timestamp >= TIMESTAMP_SUB('{{ max_timestamp }}', INTERVAL 5 DAY)
        {% endif %}
),

messages AS (
    SELECT *
    FROM {{ source("STRIDE_NUMIA", "stride_message_events") }}
    WHERE
        event_type IN ('tx', 'message')
        {% if is_incremental() %}
            AND block_timestamp >= TIMESTAMP_SUB('{{ max_timestamp }}', INTERVAL 5 DAY)
        {% endif %}
),

joined AS (
    SELECT
        tx_id,
        MAX(block_timestamp) AS block_timestamp,
        MAX(failed_transactions.block_height) AS block_height,
        MAX(failed_transactions.tx_index) AS tx_index,
        MAX(gas_used) AS gas_used,
        MAX(gas_wanted) AS gas_wanted,
        MAX(date) AS date,
        MAX(
            CASE
                WHEN event_type = 'tx' THEN JSON_EXTRACT_SCALAR(event_attributes, '$.fee_payer')
                WHEN event_type = 'message' THEN JSON_EXTRACT_SCALAR(event_attributes, '$.sender')
            END
        ) AS from_address,
        SAFE_DIVIDE(
            MAX(CASE
                WHEN event_type = 'tx' THEN SAFE_CAST(REGEXP_REPLACE(JSON_EXTRACT_SCALAR(event_attributes, '$.fee'), 'ustrd', '') AS FLOAT64)
            END),
            1e6
        ) AS tx_fee
    FROM failed_transactions
    LEFT JOIN messages ON failed_transactions.tx_id = messages.tx_hash
    GROUP BY 1
)

SELECT
    block_height,
    block_timestamp,
    DATE(block_timestamp) AS raw_date,
    tx_id,
    tx_index,
    from_address,
    gas_used,
    gas_wanted,
    tx_fee,
    CASE WHEN p.price IS NULL THEN NULL ELSE SAFE_MULTIPLY(tx_fee, p.price) END AS gas_usd,
    'stride' AS chain
FROM joined j
LEFT JOIN prices p ON DATE(j.block_timestamp) = p.date