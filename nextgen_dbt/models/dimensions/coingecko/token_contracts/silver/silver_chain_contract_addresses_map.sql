{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="chain_contract_addresses_map",
    materialized="incremental",
    unique_key=["coingecko_token_id", "chain", "contract_address"],
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL",
    database="SILVER",
    schema="COINGECKO_TOKEN_CONTRACTS"
) }}

-- Silver layer: Combine metadata and seed sources, then deduplicate
-- Stellar normalization and address lowercasing are handled in Bronze layer
-- Matches legacy dim_coingecko_token_map logic
--
-- LEGACY MAPPING:
--   - Maps to: dim_coingecko_token_map.sql
--   - CTE: token_metadata UNION (lines 7-42) - combines CoinGecko metadata and seed
--   - Final SELECT: deduplication with QUALIFY (lines 70-78)
--   - Legacy: UNION of token_metadata (lines 7-32) and manually_added_tokens_seed (lines 33-42)
--   - Legacy: QUALIFY row_number() over (partition by lower(chain), lower(address) order by priority) = 1 (line 78)
--   - NextGen: UNION happens here in Silver (bronze models are already normalized)
--
-- INCREMENTAL PROCESSING:
--   - Step 1: UNIONs all rows from bronze_chain_contract_addresses_coingecko (priority 1) and bronze_chain_contract_addresses_seed (priority 2)
--   - Step 2: Applies QUALIFY to deduplicate: when multiple rows exist for same (chain, contract_address), keeps the one with lower priority
--   - Step 3: Filters out rows that already exist in Silver (incremental filter - performance optimization for ~25K row table)
--   - Step 4: Merge strategy uses unique_key to insert remaining rows (filter ensures only new rows reach merge)
--   - Unique Key: ["coingecko_token_id", "chain", "contract_address"] - preserves all historical mappings
--   - Merge Strategy: Uses unique_key to insert new rows (existing rows are filtered out in Step 3)
--   - Important: Filter is applied AFTER QUALIFY to preserve priority-based deduplication
--   - Edge Case: If Bronze is rebuilt (full-refresh), Bronze may send rows that exist in Silver.
--     In this case, use full-refresh for Silver to ensure updates are processed: `dbt run --full-refresh --select silver_chain_contract_addresses_map`
--
-- VULNERABILITY CLASSIFICATION: NON-SCD2 mapping helper with a tied-priority edge case.
--   The QUALIFY `ORDER BY priority` has no tertiary tiebreaker; when bronze emits two
--   CG-API rows for the same (chain, contract_address) — both at `priority=1` —
--   Snowflake resolves the tie non-deterministically across runs. Combined with the
--   3-col `unique_key=[coingecko_token_id, chain, contract_address]` and the NOT-IN
--   incremental filter below, distinct cg_id winners across runs accumulate as separate
--   rows for the same (chain, contract_address) in this silver, surfacing downstream
--   through `coingecko_contract_metadata`.
--
--   The C-path SCD2 dim (`gold_coingecko_token_contracts` →
--   `vw_coingecko_token_contracts_canonical`) handles the collision case explicitly via
--   `coingecko_canonical_overrides_seed.csv` (3-rule precedence — pc cross-ref → seed
--   non-NULL pick → seed NULL=exclusion). Legacy B-path consumers
--   (`silver_coingecko_token_unified_by_chain` → `daily_token_prices_by_chain`) do not
--   currently consume that resolution; this model is slated for deprecation when the
--   legacy B-path retires.

with all_token_metadata as (
    -- Legacy: dim_coingecko_token_map.sql token_metadata CTE UNION (lines 7-42)
    -- Combines CoinGecko metadata (priority 1) and seed data (priority 2)
    select * from {{ ref("bronze_chain_contract_addresses_coingecko") }}  -- Legacy: token_metadata CTE (lines 7-32)
    
    union all
    
    select * from {{ ref("bronze_chain_contract_addresses_seed") }}  -- Legacy: manually_added_tokens_seed (lines 33-42)
),

-- Legacy: dim_coingecko_token_map.sql final SELECT with QUALIFY (lines 70-78)
-- Deduplicate: When multiple rows exist for same (chain, contract_address), keep the one with lower priority
-- Legacy: qualify row_number() over (partition by lower(chain), lower(address) order by priority) = 1 (line 78)
deduplicated as (
    select 
        coingecko_token_id,
        chain,
        contract_address,
        json,
        symbol,
        decimals,
        source_system,
        ingested_at
    from all_token_metadata
    qualify row_number() over (
        partition by lower(chain), lower(contract_address)
        order by priority
    ) = 1
)

select 
    coingecko_token_id,
    chain,
    contract_address,
    json,
    symbol,
    decimals,
    source_system,
    ingested_at
from deduplicated
{% if is_incremental() %}
    -- Incremental filter: Skip rows that already exist in Silver
    -- Filter is applied AFTER QUALIFY (via CTE) to preserve priority-based deduplication
    -- Bronze already filters, so this is primarily a performance optimization
    -- Note: If Bronze is rebuilt, use full-refresh for Silver to ensure updates are processed
    where (coingecko_token_id, chain, contract_address) not in (
        select coingecko_token_id, chain, contract_address 
        from {{ this }}
        where coingecko_token_id is not null
          and chain is not null
          and contract_address is not null
    )
{% endif %}

