{{
    config(
        materialized='incremental',
        unique_key='date',
        incremental_strategy='merge',
        tags=['cardano', 'artemis-bigquery'],
    )
}}

{% set max_date = get_max_timestamp(this, 'date') %}

WITH tx_daily AS (
    SELECT
        DATETIME_TRUNC(block_time, DAY) AS date,
        COUNT(DISTINCT tx_hash) AS txns,
        SUM(fee) / 1e6 AS fees_native,
        MAX(epoch_no) AS epoch_no
    FROM {{ source('CARDANO_MAINNET', 'tx') }}
    WHERE block_time IS NOT NULL
    {% if is_incremental() %}
        AND DATETIME_TRUNC(block_time, DAY) >= DATETIME('{{ max_date }}')
    {% endif %}
    GROUP BY 1
),
-- Input addresses: look up the previous transaction's outputs to find the sender address
input_addresses AS (
    SELECT
        DATETIME_TRUNC(tx.block_time, DAY) AS date,
        JSON_VALUE(prev_out, '$.out_address') AS address
    FROM {{ source('CARDANO_MAINNET', 'tx_in_out') }} txio
    INNER JOIN {{ source('CARDANO_MAINNET', 'tx') }} tx
        ON txio.epoch_no = tx.epoch_no
        AND txio.slot_no = tx.slot_no
        AND txio.txidx = tx.txidx
    CROSS JOIN UNNEST(JSON_QUERY_ARRAY(txio.inputs)) AS inp
    INNER JOIN {{ source('CARDANO_MAINNET', 'tx_in_out') }} prev_txio
        ON prev_txio.slot_no = CAST(JSON_VALUE(inp, '$.in_slot_no') AS INT64)
        AND prev_txio.txidx = CAST(JSON_VALUE(inp, '$.in_txidx') AS INT64)
    CROSS JOIN UNNEST(JSON_QUERY_ARRAY(prev_txio.outputs)) AS prev_out
    WHERE CAST(JSON_VALUE(prev_out, '$.out_idx') AS INT64) = CAST(JSON_VALUE(inp, '$.in_idx') AS INT64)
        AND JSON_VALUE(prev_out, '$.out_address') IS NOT NULL
    {% if is_incremental() %}
        AND DATETIME_TRUNC(tx.block_time, DAY) >= DATETIME('{{ max_date }}')
    {% endif %}
),
-- Output addresses: directly from the transaction's outputs
output_addresses AS (
    SELECT
        DATETIME_TRUNC(tx.block_time, DAY) AS date,
        JSON_VALUE(f, '$.out_address') AS address
    FROM {{ source('CARDANO_MAINNET', 'tx_in_out') }} txio
    INNER JOIN {{ source('CARDANO_MAINNET', 'tx') }} tx
        ON txio.epoch_no = tx.epoch_no
        AND txio.slot_no = tx.slot_no
        AND txio.txidx = tx.txidx
    CROSS JOIN UNNEST(JSON_QUERY_ARRAY(txio.outputs)) AS f
    WHERE JSON_VALUE(f, '$.out_address') IS NOT NULL
    {% if is_incremental() %}
        AND DATETIME_TRUNC(tx.block_time, DAY) >= DATETIME('{{ max_date }}')
    {% endif %}
),
unique_daily_addresses AS (
    SELECT date, address FROM input_addresses
    UNION DISTINCT
    SELECT date, address FROM output_addresses
),
dau_daily AS (
    SELECT
        date,
        COUNT(DISTINCT address) AS dau
    FROM unique_daily_addresses
    GROUP BY 1
)

SELECT
    td.date,
    td.txns,
    dd.dau,
    td.fees_native,
    0.2 * td.fees_native AS revenue_native,
    td.epoch_no
FROM tx_daily td
LEFT JOIN dau_daily dd ON td.date = dd.date
WHERE td.date < DATETIME_TRUNC(CAST(CURRENT_TIMESTAMP() AS DATETIME), DAY)
