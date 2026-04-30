{{ 
    config(
        materialized='incremental',
        incremental_strategy='merge',
        unique_key=['block_timestamp', 'tx_hash', 'event_index'],
        snowflake_warehouse='AERODROME'
    )
}}

-- this tracks all AERO withdrawals / transfers from the Aerodrome: Voting Escrowed contract

SELECT 
    block_timestamp
    , tx_hash 
    , event_index
    , topic_0 
    , LOWER(decoded_log:"from"::VARCHAR) AS from_address 
    , LOWER(decoded_log:"to"::VARCHAR) AS to_address
    , decoded_log:"value" / POW(10, 18) AS value -- adjusted for AERO decimal places
FROM {{ source('BASE_FLIPSIDE', 'ez_decoded_event_logs') }}
WHERE topic_0 = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef' -- transfer event
    AND LOWER(contract_address) = LOWER('0x940181a94A35A4569E4529A3CDfB74e38FD98631') -- AERO
    AND LOWER(decoded_log:"from"::VARCHAR) = LOWER('0xeBf418Fe2512e7E6bd9b87a8F0f294aCDC67e6B4') -- Aerodrome: Voting Escrowed contract
    {% if is_incremental() %}
        AND block_timestamp >= (SELECT MAX(this.block_timestamp) FROM {{ this }} as this)
    {% endif %}