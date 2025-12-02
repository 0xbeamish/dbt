{{
    config(
        materialized="incremental",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_vat_fold",
        unique_key=["transaction_hash", "event_index"]
    )
}}

SELECT
    block_timestamp,
    transaction_hash,
    event_index,
    PC_DBT_DB.PROD.HEX_TO_UTF8(RTRIM(topics[1], '0')) as ilk,
    topics[2]::string as u,
    PC_DBT_DB.PROD.HEX_TO_INT(RIGHT(topics[3], 64))::number / 1e18 / 1e9 as rate, -- Divide in 2 separate steps to avoid precision-loss
FROM {{ ref('fact_ethereum_events') }}
WHERE topics [0] = '0xb65337df00000000000000000000000000000000000000000000000000000000'
AND contract_address = lower('0x35D1b3F3D7966A1DFe207aa4514C12a259A0492B')
{% if is_incremental() %}
AND block_timestamp >= (SELECT dateadd('day', -3, MAX(block_timestamp)) FROM {{ this }})
{% endif %}