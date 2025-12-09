{{ config(materialized="table", snowflake_warehouse="TEMPO_ANDANTINO") }}

SELECT 
    block_timestamp
    , transaction_hash
    , decoded_log:admin::STRING as admin
    , decoded_log:currency::STRING as currency
    , decoded_log:name::STRING as name
    , decoded_log:quoteToken::STRING as quoteToken
    , decoded_log:symbol::STRING as symbol
    , decoded_log:token::STRING as token
    , decoded_log:tokenId::NUMBER as tokenId
FROM {{ ref('fact_tempo_andantino_decoded_events') }}
WHERE LOWER(topic_zero) = LOWER('0xaa63cb9ce3fadcd8a4edeec3460c4b3930e838803f6220fa00cb93dacdd63e01')
    AND event_name = 'TokenCreated'