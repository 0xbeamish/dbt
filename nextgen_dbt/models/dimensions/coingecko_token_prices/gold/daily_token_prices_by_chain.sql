{# Full refresh protection: when --full-refresh is passed but allow var is false,
   get_lookback_days() returns none. Override to default lookback so the model
   runs as a normal incremental instead of rendering WHERE date >= -None. #}
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_dimensions", false) %}
{% set lookback_days = 3 if (_protected and _raw_lookback is none) else _raw_lookback %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="daily_token_prices_by_chain",
    materialized="incremental",
    unique_key=["date", "chain", "contract_address"],
    incremental_strategy="merge",
    cluster_by=["chain", "date", "contract_address"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_dimensions", false)
) }}

-- GOLD.DIMENSIONS: Daily token pricing by chain and contract address
-- Final pricing table keyed by (date, chain, contract_address) for downstream joins
-- Used by unification processed layer for token and native transfer pricing
--
-- This is a simple pass-through/aggregation from Silver:
--   - Silver already has (coingecko_id, chain, date, price, contract_address, decimals, symbol)
--   - Gold deduplicates and ensures one row per (date, chain, contract_address)
--   - All business logic and chain expansion handled in Silver
--
-- Why deduplicate here?
--   - Silver may have multiple rows per (coingecko_id, chain, date) if dimension table has duplicates
--   - Gold ensures clean, deduplicated output for downstream consumption
--   - max() aggregations are safe because:
--     * price: Should be identical for same (coingecko_id, date) across all chains
--     * decimals: Constant per (chain, contract_address) - max() is fine (should be same value)
--     * symbol: Constant per (chain, contract_address) - max() is fine (should be same value)
--
-- Why drop coingecko_id?
--   - Legacy macros (get_multiple_coingecko_price_with_latest, get_coingecko_prices_on_chains) don't output coingecko_id
--   - Downstream joins use (chain, contract_address) - coingecko_id not needed
--   - contract_address already uniquely identifies the token on that chain
--   - Keeps output focused on what's needed for joins
--
-- INCREMENTAL PROCESSING:
--   - Selects from silver_coingecko_token_unified_by_chain (already has chain context)
--   - Groups by (date, chain, contract_address) and applies max() aggregations (deduplication)
--   - Date-based filter: date >= dateadd(day, -3, max(date)) from existing table (3-day lookback)
--   - Filters out existing (date, chain, contract_address) pairs from Gold table during incremental runs
--   - Unique Key: ["date", "chain", "contract_address"] - preserves all historical dates per chain/contract
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Rationale: 3-day lookback ensures we reprocess recent dates to catch updates from upstream Silver table.
--     If Silver has multiple rows per (date, chain, contract_address), max() ensures one row
--
-- LEGACY MAPPING:
--   - Maps to: get_multiple_coingecko_price_with_latest.sql macro (lines 61-91)
--   - Also maps to: get_coingecko_prices_on_chains.sql macro (lines 93-139)
--   - Legacy: Joins fact_coingecko_token_date_adjusted_gold to dim_coingecko_token_map (lines 65, 73, 79, 98, 110, 121)
--   - Legacy: Combines historical + latest snapshot with UNION (lines 70-81, 107-128)
--   - Legacy: Deduplicates with max() grouped by date, contract_address (lines 83-90, 130-138)
--   - Legacy output: (date, chain, contract_address, decimals, symbol, price) - no coingecko_id
--   - NextGen: Chain expansion happens in Silver, Gold just deduplicates

select
    date,
    chain,
    contract_address,  -- Already lowercased in dim_chain_contract_addresses
    -- Aggregations: max() is safe because these should be constant per (chain, contract_address)
    -- If duplicates exist, max() ensures we get a value (decimals/symbol should be identical anyway)
    max(decimals) as decimals,
    max(symbol) as symbol,
    max(price) as price,  -- Should be identical for same (coingecko_id, date), but max() ensures deduplication
    -- Propagate metadata: Use MAX() for consistency (should be same across duplicates) (standardized order)
    max(extraction_date) as extraction_date,  -- Most recent extraction_date
    max(coingecko_timestamp_ms) as coingecko_timestamp_ms,  -- Most recent CoinGecko timestamp (in milliseconds)
    max(source_system) as source_system,
    max(source_table) as source_table,
    max(row_created_at) as row_created_at,  -- Most recent row creation
    max(row_updated_at) as row_updated_at,  -- Most recent row update from upstream
    current_timestamp::timestamp_ntz as row_updated_at_gold  -- When this row was last updated in this table
    -- Note: coingecko_id is dropped here to match legacy macro output pattern
    -- Use dim_daily_token_prices_by_id if you need coingecko_id-level lookups
from {{ ref("silver_coingecko_token_unified_by_chain") }}
{% if is_incremental() %}
    where date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
{% endif %}
-- Deduplicate: Ensure one row per (date, chain, contract_address)
-- This handles edge cases where dimension table might have duplicate mappings
group by date, chain, contract_address

