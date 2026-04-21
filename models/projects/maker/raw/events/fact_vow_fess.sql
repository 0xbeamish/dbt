{{
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "event_index"],
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_vow_fess"
    )
}}

SELECT
    block_timestamp,
    event_index,
    pc_dbt_db.prod.hex_to_int(topics[2])::double/1e45 as tab,
    transaction_hash
FROM {{ ref('fact_ethereum_events') }}
where topics[0] = '0x697efb7800000000000000000000000000000000000000000000000000000000'
and contract_address = lower('0xA950524441892A31ebddF91d3cEEFa04Bf454466')
{% if is_incremental() %}
AND block_timestamp >= (SELECT dateadd('day', -3, MAX(block_timestamp)) FROM {{ this }})
{% endif %}
