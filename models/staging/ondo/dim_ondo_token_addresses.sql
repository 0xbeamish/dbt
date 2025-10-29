{{
    config(
        materialized="table",
        snowflake_warehouse="ONDO"
    )
}}

SELECT
    DATE(block_timestamp) as date
    , 'ethereum' as chain
    , transaction_hash
    , event_name
    , decoded_log:name::STRING AS name
    , decoded_log:ticker::STRING AS token
    , decoded_log:proxy::STRING AS token_address
FROM {{ ref("fact_ethereum_decoded_events") }}
WHERE 1=1
    AND LOWER(topic_zero) = LOWER('0x7a17f95e4511303523685c183ebe78033998e1dfe6e39cfcec71d2a554524623')
        -- This topic is for creating a new GM token

UNION ALL 

SELECT
    DATE(block_timestamp) as date
    , 'bsc' as chain
    , transaction_hash
    , event_name
    , decoded_log:name::STRING AS name
    , decoded_log:ticker::STRING AS token
    , decoded_log:proxy::STRING AS token_address
FROM {{ ref("fact_bsc_decoded_events") }}
WHERE 1=1
    AND LOWER(topic_zero) = LOWER('0x7a17f95e4511303523685c183ebe78033998e1dfe6e39cfcec71d2a554524623')