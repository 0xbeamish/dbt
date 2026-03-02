{{
    config(
        materialized="table",
        snowflake_warehouse="MONAD",
    )
}}

-- Morpho Blue singleton contract address on Monad
-- Note: TVL is tracked via fact_morpho_monad_tvl.sql using event aggregation
-- This file only provides the label for the main contract

SELECT
    LOWER('0xD5D960E8C380B724a48AC59E2DfF1b2CB4a1eAee') as address,
    'Morpho Blue' as name,
    'morpho' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'lending_pool' as type,
    TO_TIMESTAMP_NTZ('2025-01-19 00:00:00') as last_updated
