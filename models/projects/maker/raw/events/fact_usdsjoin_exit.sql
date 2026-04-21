{{
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "event_index"],
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_usdsjoin_exit",
    )
}}

SELECT
    block_timestamp,
    transaction_hash,
    event_index,
    block_number,
    coalesce(decoded_log:sender::string, decoded_log:urn::string, decoded_log:token::string, decoded_log:vault::string) AS caller, -- Due to issues with the decoder we have to use coalesce and check for multiple possible keys
    coalesce(decoded_log:account::string, decoded_log:usr::string, decoded_log:user::string, decoded_log:pair::string) AS usr, -- Due to issues with the decoder we have to use coalesce and check for multiple possible keys
    coalesce(decoded_log:amount::number, decoded_log:amt::number, decoded_log:tokenCumulativeStaked::number, decoded_log:liquidity::number) / POW(10, 18) AS wad, -- Due to issues with the decoder we have to use coalesce and check for multiple possible keys
FROM {{ ref('fact_ethereum_decoded_events') }}
WHERE contract_address = lower('0x3C0f895007CA717Aa01c8693e59DF1e8C3777FEB') -- USDS Join
AND event_name = 'Exit'
{% if is_incremental() %}
    AND block_timestamp >= (SELECT MAX(block_timestamp) FROM {{ this }})
{% endif %}