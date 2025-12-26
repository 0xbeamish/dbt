{{ config(
    alias="fact_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "trace_index", "artemis_chain_id", "vm_type", "transfer_type"],
    incremental_strategy="merge",
    snowflake_warehouse="ETHEREUM_LG",
    enabled=false
) }}

-- CORE.UNIFIED: Cross-VM unified transfers (token + native)
-- ⚠️ NOT IN PRODUCTION YET - Currently disabled, placeholder for future cross-VM analytics
--
-- FUTURE IMPLEMENTATION: This model will become a UNION ALL of VM-specific outputs:
--   select * from {{ ref("fact_evm_transfers") }}  -- from core/evm/
--   union all
--   select * from {{ ref("fact_movevm_transfers") }}  -- from core/movevm/
--   union all
--   select * from {{ ref("fact_hypercore_transfers") }}  -- from core/hypercore/
--
-- CURRENT APPROACH: Use VM-specific outputs directly (core/evm/, core/movevm/, etc.)
--   - VM-specific outputs allow independent scaling by VM type
--   - Combining outputs provides more flexibility than unified base tables
--   - App-specific models consume from combined outputs when this is enabled
--
-- Purpose: Single unified view of all transfer activity across all VM types
-- Input: Will union fact_evm_transfers + fact_movevm_transfers + fact_hypercore_transfers (from core/<vm>/)

