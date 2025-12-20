{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index", "chain", "vm_type"],
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="UNIFIED",
    enabled=false
) }}

-- GOLD.UNIFIED: Cross-VM traces (all VM types)
-- ⚠️ NOT IN PRODUCTION YET - Placeholder for future cross-VM analytics
--
-- Master union of all VM-specific unified tables
-- Phase 1: EVM only (MoveVM/Hypercore may not have traces)
-- Phase 2+: Add MoveVM, Hypercore, etc. (if applicable)
-- Schema contract enforced in VM-specific unified layers
--
-- NOTE: unique_key includes vm_type to handle potential hash collisions across VM types
-- (unlikely but possible if different VMs use same hash format)
--
-- NOTE: Not all VMs have traces (e.g., MoveVM may not have trace concept)
-- This table will only include VMs that support traces
--
-- NOTE: Current production approach uses VM-specific outputs instead:
--   1. Create outputs by VM: outputs/evm/, outputs/movevm/
--   2. Combine outputs: outputs/all/ (unions VM-specific outputs)
--   3. App-specific models: outputs/stablecoins/, outputs/apps/ (consume from combined outputs)
-- This allows independent scaling by VM type and more flexible schema alignment

with unified_traces as (
    -- Union all VM-specific unified tables (schemas aligned in VM-specific unified layers)
    -- Reference: chains/evm/all/fact_evm_traces.sql
    select * from {{ ref("fact_evm_traces") }}
    {% if is_incremental() %}
        where block_timestamp >= dateadd(day, -3, (select max(block_timestamp) from {{ this }}))
    {% endif %}
    
    -- Future: Add MoveVM (if MoveVM supports traces)
    -- UNION ALL
    -- Reference: chains/movevm/all/fact_movevm_traces.sql
    -- select * from GOLD.UNIFIED.fact_movevm_traces
    -- where block_timestamp >= dateadd(day, -3, (select max(block_timestamp) from GOLD.UNIFIED.fact_traces))
    
    -- Future: Add Hypercore (if Hypercore supports traces)
    -- UNION ALL
    -- Reference: chains/hypercore/all/fact_hypercore_traces.sql
    -- select * from GOLD.UNIFIED.fact_hypercore_traces
    -- where block_timestamp >= dateadd(day, -3, (select max(block_timestamp) from GOLD.UNIFIED.fact_traces))
)

select * from unified_traces

