{{
    config(
        materialized="table",
        snowflake_warehouse="MONAD",
    )
}}

-- Uniswap V4 singleton contract addresses on Monad
-- Note: TVL is tracked via fact_uniswap_v4_monad_tvl.sql using event aggregation
-- This file only provides labels for the main contracts

SELECT
    LOWER('0x188d586ddcf52439676ca21a244753fa19f9ea8e') as address,
    'Uniswap V4' as name,
    'uniswap' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'pool_manager' as type,
    TO_TIMESTAMP_NTZ('2025-01-19 00:00:00') as last_updated

UNION ALL

SELECT
    LOWER('0x5b7ec4a94ff9bedb700fb82ab09d5846972f4016') as address,
    'Uniswap V4' as name,
    'uniswap' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'position_manager' as type,
    TO_TIMESTAMP_NTZ('2025-01-19 00:00:00') as last_updated
