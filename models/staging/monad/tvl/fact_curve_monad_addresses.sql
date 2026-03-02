{{
    config(
        materialized="table",
        snowflake_warehouse="MONAD",
    )
}}

-- Curve TVL addresses on Monad
-- Discovers all active Curve pools via TokenExchange events
-- This catches pools from all factories (stableswap, twocrypto, tricrypto)

SELECT DISTINCT
    LOWER(contract_address) as address,
    'Curve' as name,
    'curve' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'pool' as type,
    MIN(block_timestamp) as last_updated
FROM {{ ref('fact_monad_decoded_events') }}
WHERE event_name = 'TokenExchange'
GROUP BY contract_address
