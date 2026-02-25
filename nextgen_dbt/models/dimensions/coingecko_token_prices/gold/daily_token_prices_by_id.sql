{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="daily_token_prices_by_id",
    materialized="incremental",
    unique_key=["date", "coingecko_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'date')
    ],
    cluster_by=["date", "coingecko_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_dimensions", false),
    group="dimensions"
) }}

-- GOLD.DIMENSIONS: Daily token pricing by coingecko_id (no chain context)
-- Simple pass-through of unified silver pricing for coingecko_id-level lookups
-- Replaces get_coingecko_price_with_latest(coingecko_id) macro - can be joined directly instead of using macro
--
-- This is a simple view/pass-through: all business logic and combination handled in Bronze/Silver
-- Keyed by (coingecko_id, date) for simple joins when you don't need chain context
--
-- Use cases:
--   - Joining pricing when you already have coingecko_id (e.g., from dim_chain_contract_addresses)
--   - Token-level analysis that doesn't care about specific chains
--   - Replacing get_coingecko_price_with_latest(coingecko_id) macro calls
--
-- When NOT to use this:
--   - If you need to join on (chain, contract_address) - use dim_daily_chain_token_prices instead
--   - If the same coingecko_id exists on multiple chains with different prices (shouldn't happen, but be aware)
--
-- LEGACY MAPPING:
--   - Maps to: get_coingecko_price_with_latest.sql macro (entire macro, lines 1-11)
--   - Also maps to: get_coingecko_price_with_current_day.sql macro (entire macro, lines 14-28)
--   - Also maps to: get_multiple_coingecko_price_with_latest_by_ids.sql macro (entire macro, lines 30-58)
--   - Legacy: Macro combines historical + latest snapshot with UNION
--   - Legacy output: (date, price) or (date, price, coingecko_id) - no chain information
--   - NextGen: Unified silver table already combines these, so this is just a pass-through
--
-- INCREMENTAL PROCESSING:
--   - Simple pass-through from silver_coingecko_token_unified (no transformations)
--   - Filters out existing (coingecko_id, date) pairs from Gold table during incremental runs
--   - Unique Key: ["date", "coingecko_id"] - preserves all historical dates per token
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Rationale: This is a simple pass-through - all business logic handled upstream in Silver.
--     Provides coingecko_id-level pricing table for simple lookups without chain context

select 
    coingecko_id,
    date,
    price,
    -- Propagate metadata columns from silver_coingecko_token_unified (standardized order)
    extraction_date,
    coingecko_timestamp_ms,
    source_system,
    source_table,
    row_created_at,
    row_updated_at,
    current_timestamp::timestamp_ntz as row_updated_at_gold  -- When this row was last updated in this table
from {{ ref("silver_coingecko_token_unified") }}
{% if is_incremental() %}
    where (coingecko_id, date) not in (
        select coingecko_id, date from {{ this }}
    )
{% endif %}

