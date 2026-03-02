{{
    config(
        materialized="table",
        snowflake_warehouse="MONAD",
    )
}}

-- Curvance TVL addresses on Monad
-- Columns: address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated
-- Source: https://docs.curvance.com/cve/protocol-overview/contract-addresses

SELECT
    lower('0x1310f352f1389969Ece6741671c4B919523912fF') as address,
    'Curvance' as name,
    'curvance' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'lending_pool' as type,
    TO_TIMESTAMP_NTZ('2025-01-19 00:00:00') as last_updated

UNION ALL

SELECT
    lower('0x5EA0a1Cf3501C954b64902c5e92100b8A2CaB1Ac') as address,
    'Curvance' as name,
    'curvance' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'lending_pool' as type,
    TO_TIMESTAMP_NTZ('2025-01-19 00:00:00') as last_updated

UNION ALL

SELECT
    lower('0xD9E2025b907E95EcC963A5018f56B87575B4aB26') as address,
    'Curvance' as name,
    'curvance' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'lending_pool' as type,
    TO_TIMESTAMP_NTZ('2025-01-19 00:00:00') as last_updated

UNION ALL

SELECT
    lower('0xF32B334042DC1EB9732454cc9bc1a06205d184f2') as address,
    'Curvance' as name,
    'curvance' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'lending_pool' as type,
    TO_TIMESTAMP_NTZ('2025-01-19 00:00:00') as last_updated
