{{
    config(
        materialized="incremental",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_vat_frob",
        unique_key=["transaction_hash", "event_index"]
    )
}}

SELECT
    block_timestamp,
    transaction_hash,
    event_index,
    pc_dbt_db.prod.HEX_TO_UTF8(rtrim(topics [1], 0)) as ilk,
    '0x' || SUBSTR(data, 227, 40) as u,     -- u
    '0x' || SUBSTR(data, 291, 40) as v,    -- v
    '0x' || SUBSTR(data, 355, 40) as w,   -- w
    PC_DBT_DB.PROD.hex_to_signed_int(SUBSTR(data, 395, 64))::number / 1e18 as dink,  -- dink
    PC_DBT_DB.PROD.hex_to_signed_int(SUBSTR(data, 459, 64))::number / 1e18 as dart
FROM {{ ref("fact_ethereum_events") }}
WHERE topics [0] = '0x7608870300000000000000000000000000000000000000000000000000000000'
AND contract_address = lower('0x35D1b3F3D7966A1DFe207aa4514C12a259A0492B')
{% if is_incremental() %}
AND block_timestamp >= (SELECT dateadd('day', -3, MAX(block_timestamp)) FROM {{ this }})
{% endif %}
