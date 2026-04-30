{{ config(
    alias="chain_contract_addresses_seed",
    materialized="view",
    database="RAW",
    schema="COINGECKO_TOKEN_CONTRACTS",
    snowflake_warehouse='NEXT_GEN_XL'
) }}

-- RAW layer: Pass-through view over dim_chain_contract_addresses seed
-- Explicitly lists columns to prevent schema drift
--
-- Design decision: Materialized as view (not table) because:
--   - Seed is small (~147 rows) and static
--   - View always reflects current seed file state (no stale data risk)
--   - No performance benefit from materialization at this size
--   - Bronze layer handles incremental processing downstream

select
    coingecko_token_id,
    symbol,
    chain,
    contract_address,
    decimals
from {{ ref("dim_chain_contract_addresses_seed") }}

