{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_usdsjoin_exit",
        unique_key=["transaction_hash", "event_index"],
    )
}}

SELECT
    block_timestamp,
    transaction_hash,
    event_index,
    block_number,
    decoded_log:sender::string AS caller,
    decoded_log:account::string AS usr,
    decoded_log:amount::number / POW(10, 18) AS wad
FROM {{ ref('fact_ethereum_decoded_events') }}
WHERE contract_address = lower('0x3C0f895007CA717Aa01c8693e59DF1e8C3777FEB') -- USDS Join
AND event_name = 'Exit'
{% if is_incremental() %}
    AND block_timestamp >= (SELECT MAX(block_timestamp) FROM {{ this }})
{% endif %}