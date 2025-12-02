{{
    config(
        materialized="incremental",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_vat_move",
        unique_key=["transaction_hash", "event_index"]
    )
}}

SELECT
    block_timestamp,
    transaction_hash,
    event_index,
    '0x' || right(topics [1], 40) as src_address,
    '0x' || right(topics [2], 40) as dst_address,
    topics [3] / 1e45 as rad
FROM {{ ref('fact_ethereum_events')}}
WHERE topics [0] = '0xbb35783b00000000000000000000000000000000000000000000000000000000'
AND contract_address = lower('0x35D1b3F3D7966A1DFe207aa4514C12a259A0492B')
{% if is_incremental() %}
AND block_timestamp >= (SELECT dateadd('day', -3, MAX(block_timestamp)) FROM {{ this }})
{% endif %}
