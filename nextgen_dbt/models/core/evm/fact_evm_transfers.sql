{% set lookback_days = get_lookback_days() %}

{# Warehouse selection must be outside config() to avoid recursion #}
{%- set target_relation = adapter.get_relation(database='CORE', schema='EVM', identifier='transfers') -%}
{%- set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (target_relation is not none and not flags.FULL_REFRESH) else 'NEXTGEN_EVM_2XL' -%}

{{ config(
    alias="transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "trace_index", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["transfer_type", "artemis_chain_id", "block_date"],
    snowflake_warehouse=warehouse_size,
    enabled=false,
    database="CORE",
    schema="EVM",
    group="evm_core"
) }}

-- GOLD.UNIFIED: EVM transfers (token + native)
-- Union of token transfers and native transfers for single unified view
-- Operates on processed transfer tables (fact_evm_token_transfers, fact_evm_native_transfers)
-- Token transfers use unified architecture: standardized → token_transfers (classification + pricing)
-- Phase 1: EVM only
--
-- NOTE: Legacy filtering removed - This model processes ALL transfers across all EVM chains
--   - Legacy approach: Used `chain_agnostic_id` to filter transfers by contract_address
--     (e.g., `contract_address = 'eip155:{chain_agnostic_id}:native'` for native,
--           `contract_address <> 'eip155:{chain_agnostic_id}:native'` for token)
--   - New approach: No contract_address filtering - processes all transfers from unified tables
--   - Rationale: Upstream tables (fact_token_transfers, fact_native_transfers) already
--     separate native vs token transfers, and we're building a unified cross-chain view
--   - Impact: Simpler logic, no subset filtering needed, full coverage of all transfers

-- GOLD.UNIFIED: EVM transfers (token + native)
-- Explicit column list — token_transfers no longer materializes pricing columns,
-- so SELECT * UNION ALL is not possible. Token-side pricing columns are NULL here;
-- consumers needing token pricing should use vw_evm_token_transfers_enriched.
-- Native transfers still materialize pricing (simple chain-level join, different concern).
--
-- INCREMENTAL STRATEGY: Hash-based incremental loading (propagates hash from upstream)
--   - Upstream models (fact_evm_token_transfers, fact_evm_native_transfers) provide source_row_hash
--   - Uses hash-based filtering to skip unchanged records
--   - Chain-aware logic handled upstream (new chains get full load)
--
-- CLUSTERING: Optimized for UNION ALL efficiency and query performance
--   - Clustered by transfer_type, artemis_chain_id, block_date
--   - transfer_type first (2 values) matches UNION ALL structure (token transfers, then native transfers)
--   - Creates 2 large partitions instead of many smaller ones (better for sort efficiency)
--   - Reduces sort cost during UNION ALL (minimal re-sorting needed, data already grouped by type)
--   - Enables partition pruning for queries filtering by transfer_type


with unified_transfers as (
    select
        block_timestamp,
        block_date,
        block_number,
        transaction_hash,
        transaction_index,
        event_index,
        -1 as trace_index,
        contract_address,
        from_address,
        to_address,
        amount_raw,
        null::float as amount_native,
        null::float as amount_usd,
        null::float as price_usd,
        null::varchar as token_symbol,
        'token' as transfer_type,
        artemis_chain_id,
        vm_type,
        source_system,
        ingested_at,
        source_row_hash
    from {{ ref("fact_evm_token_transfers") }} tt
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}

    union all

    select
        block_timestamp,
        block_date,
        block_number,
        transaction_hash,
        transaction_index,
        event_index,
        trace_index,
        contract_address,
        from_address,
        to_address,
        amount_raw,
        amount_native,
        amount_usd,
        price_usd,
        token_symbol,
        transfer_type,
        artemis_chain_id,
        vm_type,
        source_system,
        ingested_at,
        source_row_hash
    from {{ ref("fact_evm_native_transfers") }} nt
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
)

select
    *,
    -- Address validation flags (for credits/debits filtering)
    -- Centralizes burn/null address exclusion logic - addresses should be moved to dimension table in future
    lower(from_address) not in (
        lower('0x0000000000000000000000000000000000000000'),  -- Burn address
        lower('T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'),  -- Tron null address
        lower('system')  -- System address
    ) as is_valid_from_address,
    lower(to_address) not in (
        lower('0x0000000000000000000000000000000000000000'),  -- Burn address
        lower('T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'),  -- Tron null address
        lower('system')  -- System address
    ) as is_valid_to_address,
    -- Balance validity flag: Combines amount + date checks (address validation handled separately)
    -- Used by credits/debits tables along with address flags to filter valid balance-affecting transfers
    (amount_raw > 0
    and block_date < to_date(sysdate()))  -- Exclude today (incomplete data)
    as is_valid_for_balances
from unified_transfers

