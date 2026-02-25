{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="coingecko_token_unified_by_chain",
    materialized="incremental",
    unique_key=["coingecko_id", "chain", "contract_address", "date"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'date')
    ],
    cluster_by=["date", "chain", "coingecko_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="SILVER",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_dimensions", false),
    group="dimensions"
) }}

-- Silver layer: Expand unified pricing by chain to add chain-specific metadata
-- 
-- PURPOSE:
--   CoinGecko provides ONE price per (coingecko_id, date), but the same token can exist on multiple
--   chains with different contract_addresses, decimals, and symbols. This model joins unified pricing
--   to dim_chain_contract_addresses to create one row per (coingecko_id, chain, date) with correct
--   chain-specific metadata for downstream joins.
--
-- HOW IT WORKS:
--   1. Takes unified pricing from silver_coingecko_token_unified (by coingecko_id only)
--   2. Joins to dim_chain_contract_addresses to expand by chain
--   3. Result: One price row × N chains = N rows with same price but different chain metadata
--
-- OUTPUT:
--   One row per (coingecko_id, chain, date) with:
--   - Same price for all chains (CoinGecko doesn't price by chain)
--   - Correct contract_address, decimals, symbol per chain (from dim_chain_contract_addresses)
--
-- DEPENDENCY NOTE:
--   References dim_chain_contract_addresses (Gold layer) from Silver. This is acceptable because:
--   - dim_chain_contract_addresses is a lightweight view (always current)
--   - This is dimension enrichment logic (adding chain metadata to pricing)
--
-- LEGACY MAPPING:
--   - Maps to: get_multiple_coingecko_price_with_latest.sql macro (lines 61-91)
--   - Also maps to: get_coingecko_prices_on_chains.sql macro (lines 93-139)
--   - Legacy: Macros joined fact_coingecko_token_date_adjusted_gold to dim_coingecko_token_map
--   - Legacy output: (date, chain, contract_address, decimals, symbol, price) - no coingecko_id
--   - NextGen: This join happens in Silver instead of in macros, enabling bulk operations across all chains
--
-- INCREMENTAL PROCESSING:
--   - Joins unified pricing (from silver_coingecko_token_unified) to dim_chain_contract_addresses
--   - Expands pricing by chain (one price row × N chains = N rows with same price but different chain metadata)
--   - Filters out existing (coingecko_id, chain, date) pairs from Silver table during incremental runs
--   - Unique Key: ["coingecko_id", "chain", "date"] - preserves all historical dates per chain
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Rationale: Downstream Gold table needs chain-specific metadata for joins on (chain, contract_address).
--     Chain expansion happens here - if a token exists on 3 chains, one price row becomes 3 rows
select 
    p.coingecko_id,
    m.chain,  -- Added: Chain context from dimension table
    p.date,
    p.price,  -- Same price for all chains (CoinGecko doesn't price by chain)
    m.contract_address,  -- Added: Required for downstream joins on (chain, contract_address)
    m.decimals,  -- Added: Chain-specific decimals (e.g., 18 on NEAR, 9 on Solana)
    m.symbol,  -- Added: Chain-specific symbol (usually same, but can differ)
    -- Metadata columns for debugging and lineage tracking (standardized order)
    p.extraction_date,
    p.coingecko_timestamp_ms,
    p.source_system,
    p.source_table,
    current_timestamp::timestamp_ntz as row_created_at,  -- Fresh timestamp when row is created in this table
    current_timestamp::timestamp_ntz as row_updated_at  -- When this row was last updated in this table
from {{ ref("silver_coingecko_token_unified") }} p
inner join {{ ref("coingecko_contract_metadata") }} m
    on p.coingecko_id = m.coingecko_token_id
{% if is_incremental() %}
    where (p.coingecko_id, m.chain, m.contract_address, p.date) not in (
        select coingecko_id, chain, contract_address, date from {{ this }}
    )
{% endif %}

