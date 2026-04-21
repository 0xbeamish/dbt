{{
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "event_index"],
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_dssvesttransferrable_vest"
    )
}}


SELECT
    block_timestamp,
    transaction_hash,
    event_index,
    PC_DBT_DB.PROD.HEX_TO_INT(topics[1]) as _id,
    PC_DBT_DB.PROD.HEX_TO_INT(data) as _max_amt
FROM {{ ref('fact_ethereum_events') }}
where contract_address = lower('0x6D635c8d08a1eA2F1687a5E46b666949c977B7dd')
and topics[0] = '0xa2906882572b0e9dfe893158bb064bc308eb1bd87d1da481850f9d17fc293847'
{% if is_incremental() %}
AND block_timestamp >= (SELECT dateadd('day', -3, MAX(block_timestamp)) FROM {{ this }})
{% endif %}
