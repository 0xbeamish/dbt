{{
    config(
        materialized='incremental',
        snowflake_warehouse='AERODROME',
        incremental_strategy='merge',
        unique_key=['tx_hash', 'trace_index'],
        database='aerodrome',
        schema='raw',
        alias='fact_aerodrome_trace_fees'
    )
}}

WITH trace_fees AS (
    SELECT
        t.tx_hash,
        -- Decode pool address from the input bytes (bytes 35-74 of hex input = chars 10+24*2 to 10+24*2+40)
        '0x' || LOWER(SUBSTR(t.input, 35, 40)) AS pool_address,
        -- Decode fee from last 4 hex chars of output (fee in pips)
        TRY_TO_NUMBER(RIGHT(t.output, 6), 'XXXXXX') AS fee_pips,
        t.trace_index,
        t.block_timestamp
    FROM {{ source('BASE_FLIPSIDE', 'fact_traces') }} t
    WHERE t.to_address = LOWER('0x5e7bb104d84c7cb9b682aac2f3d509f5f406809a') -- CLFactory
        AND LEFT(t.input, 10) = '0x35458dcc' -- getSwapFee(address) selector
        {% if is_incremental() %}
            AND t.block_timestamp >= (SELECT DATEADD('day', -3, MAX(block_timestamp)) FROM {{ this }})
        {% endif %}
)

SELECT
    tx_hash,
    trace_index,
    pool_address,
    fee_pips / 1000000.0 AS swap_fee_pct,
    block_timestamp
FROM trace_fees
WHERE fee_pips IS NOT NULL
    AND fee_pips > 0
