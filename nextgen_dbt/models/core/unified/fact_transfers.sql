{{ config(
    alias="fact_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "trace_index", "chain", "vm_type", "transfer_type"],
    incremental_strategy="merge",
    snowflake_warehouse="ETHEREUM_LG",
    enabled=false
) }}

-- GOLD.UNIFIED: All transfers (token + native)
-- Union of token transfers and native transfers for single unified view
-- Operates on processed transfer tables (fact_token_transfers, fact_native_transfers)
-- Phase 1: EVM only
-- Phase 2+: Will expand to support MoveVM, Hypercore, etc. as transfer logic is added
--
-- NOTE: Legacy filtering removed - This model processes ALL transfers across all chains/VMs
--   - Legacy approach: Used `chain_agnostic_id` to filter transfers by contract_address
--     (e.g., `contract_address = 'eip155:{chain_agnostic_id}:native'` for native,
--           `contract_address <> 'eip155:{chain_agnostic_id}:native'` for token)
--   - New approach: No contract_address filtering - processes all transfers from unified tables
--   - Rationale: Upstream tables (fact_token_transfers, fact_native_transfers) already
--     separate native vs token transfers, and we're building a unified cross-chain view
--   - Impact: Simpler logic, no subset filtering needed, full coverage of all transfers

-- GOLD.UNIFIED: All transfers (token + native)
-- Clean UNION ALL - schemas aligned upstream in fact_token_transfers and fact_native_transfers
-- Both tables now include: event_index, trace_index, token_symbol, transfer_type for union compatibility

select * from {{ ref("fact_token_transfers") }}
{% if is_incremental() %}
    where block_date >= dateadd(day, -3, (select max(block_date) from {{ this }}))
{% endif %}

union all

select * from {{ ref("fact_native_transfers") }}
{% if is_incremental() %}
    where block_date >= dateadd(day, -3, (select max(block_date) from {{ this }}))
{% endif %}

