{{
    config(
        materialized="table",
        snowflake_warehouse="MONAD",
    )
}}

-- Euler v2 TVL addresses on Monad
-- Dynamically discovers vault addresses from ProxyCreated events
-- Source: Euler v2 Factory contract

SELECT
    LOWER(decoded_log:proxy::STRING) as address,
    'Euler' as name,
    'euler' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'lending_pool' as type,
    block_timestamp as last_updated
FROM {{ ref('fact_monad_decoded_events') }}
WHERE LOWER(contract_address) = LOWER('0xba4Dd672062dE8FeeDb665DD4410658864483f1E')
  AND event_name = 'ProxyCreated'
