{{
    config(
        materialized="table",
        snowflake_warehouse="MONAD",
    )
}}

-- Neverland TVL addresses on Monad (Aave v3 fork)
-- Dynamically discovers aToken addresses from ReserveInitialized events
-- Source: Neverland PoolConfigurator contract

SELECT
    LOWER(decoded_log:aToken::STRING) as address,
    'Neverland' as name,
    'neverland' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'lending_pool' as type,
    block_timestamp as last_updated
FROM {{ ref('fact_monad_decoded_events') }}
WHERE LOWER(contract_address) = LOWER('0x193672b2454850ee247435e365a87f7cb857a0f7')
  AND event_name = 'ReserveInitialized'
  AND decoded_log:aToken::STRING IS NOT NULL
