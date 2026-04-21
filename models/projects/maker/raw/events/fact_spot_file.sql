{{
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "event_index"],
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_spot_file"
    )
}}


SELECT
    block_timestamp,
    event_index,
    pc_dbt_db.prod.HEX_TO_UTF8(rtrim(topics[2], 0)) as ilk,
    transaction_hash
FROM {{ ref('fact_ethereum_events') }}
where topics[0] = '0x1a0b287e00000000000000000000000000000000000000000000000000000000'
and contract_address ilike '0x65C79fcB50Ca1594B025960e539eD7A9a6D434A3'
{% if is_incremental() %}
AND block_timestamp >= (SELECT dateadd('day', -3, MAX(block_timestamp)) FROM {{ this }})
{% endif %}
