{{ config(
    alias="contract_metadata",
    materialized="view",
    database="GOLD",
    schema="COINGECKO_TOKEN_CONTRACTS",
    snowflake_warehouse='NEXT_GEN_XL'
) }}

-- GOLD.DIMENSIONS: Unified chain contract address mapping
-- Maps coingecko_token_id to (chain, contract_address, symbol, decimals)

-- Used by dim_daily_token_prices to join prices to chains/contract_addresses
-- Materialized as view for maximum freshness (lightweight, always current)
--
-- LEGACY MAPPING:
--   - Maps to: dim_coingecko_token_map.sql (entire file, lines 1-78)
--   - Legacy: Materialized as view (line 1: {{config(materialized="view")}})
--   - Legacy: Final output (lines 70-78) - same columns as this model
--   - NextGen: Simple pass-through view over silver (no additional logic)
--   - NextGen: Added source_system and ingested_at columns for audit trail
--
-- INCREMENTAL PROCESSING:
--   - Materialized as view (not incremental) - always reflects current state of Silver table
--   - No incremental logic needed - view queries Silver table on every access
--   - Silver table is incremental, so view is efficient (only queries current data)
--   - Example: If Silver has bitcoin on ethereum, Gold view immediately reflects it
--   - Rationale: View ensures Gold table is always current (no stale data) without maintaining incremental state

select
    coingecko_token_id,
    chain,
    contract_address,
    json,
    symbol,
    decimals,
    source_system,
    ingested_at
from {{ ref("silver_chain_contract_addresses_map") }}

