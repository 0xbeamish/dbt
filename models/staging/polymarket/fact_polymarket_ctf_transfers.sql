{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        unique_key="transfer_id",
        incremental_strategy="merge"
    )
}}

WITH date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2024-01-01' AND date < to_date(sysdate())
),

ctf_events AS (
    SELECT
        tx_hash,
        event_index,
        DATE(block_timestamp) AS date,
        event_name,
        decoded_log
    FROM {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE LOWER(contract_address) = LOWER('0x4D97DCd97eC945f40cF65F87097ACe5EA0476045')
    AND event_name IN ('TransferSingle', 'TransferBatch')
    AND block_timestamp >= '2024-01-01'
    {% if is_incremental() %}
    AND DATE(block_timestamp) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

single_transfers AS (
    SELECT
        tx_hash, event_index, date,
        decoded_log:from::VARCHAR AS from_address,
        decoded_log:to::VARCHAR AS to_address,
        decoded_log:id::VARCHAR AS token_id,
        decoded_log:value::NUMBER AS amount
    FROM ctf_events
    WHERE event_name = 'TransferSingle'
),

batch_transfers AS (
    SELECT
        tx_hash, event_index, date,
        decoded_log:from::VARCHAR AS from_address,
        decoded_log:to::VARCHAR AS to_address,
        ids.value::VARCHAR AS token_id,
        vals.value::NUMBER AS amount
    FROM ctf_events,
        LATERAL FLATTEN(input => decoded_log:ids) ids,
        LATERAL FLATTEN(input => decoded_log:values) vals
    WHERE event_name = 'TransferBatch'
      AND ids.index = vals.index
),

all_transfers AS (
    SELECT * FROM single_transfers
    UNION ALL
    SELECT * FROM batch_transfers
),

actual_transfers AS (
    SELECT
        tx_hash || '-' || event_index || '-' || token_id || '-out' AS transfer_id,
        date,
        from_address AS address,
        token_id,
        -1 * amount AS amount
    FROM all_transfers
    WHERE from_address != '0x0000000000000000000000000000000000000000'

    UNION ALL

    SELECT
        tx_hash || '-' || event_index || '-' || token_id || '-in' AS transfer_id,
        date,
        to_address AS address,
        token_id,
        amount
    FROM all_transfers
    WHERE to_address != '0x0000000000000000000000000000000000000000'
)

SELECT
    COALESCE(a.transfer_id, 'datespine-' || d.date::VARCHAR) AS transfer_id,
    d.date,
    a.address,
    a.token_id,
    COALESCE(a.amount, 0) AS amount
FROM date_spine d
LEFT JOIN actual_transfers a ON d.date = a.date
