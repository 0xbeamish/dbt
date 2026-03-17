{{ config(materialized="table", snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL')) }}

select
    block_timestamp
    , transaction_hash
    , decoded_log:admin::string as admin
    , decoded_log:currency::string as currency
    , decoded_log:name::string as name
    , lower(decoded_log:quoteToken::string) as quoteToken
    , decoded_log:symbol::string as symbol
    , lower(decoded_log:token::string) as token
    , decoded_log:tokenId::number as tokenId
from {{ ref('fact_tempo_decoded_events') }}
where lower(topic_zero) = lower('0xaa63cb9ce3fadcd8a4edeec3460c4b3930e838803f6220fa00cb93dacdd63e01')
    and event_name = 'TokenCreated'
