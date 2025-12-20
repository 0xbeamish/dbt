{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_number", "chain", "vm_type"],
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="UNIFIED",
    enabled=false
) }}

-- GOLD.UNIFIED: Cross-VM blocks (all VM types)
-- ⚠️ NOT IN PRODUCTION YET - Placeholder for future cross-VM analytics
--
-- Master union of all VM-specific unified tables
-- Phase 1: EVM only
-- Phase 2+: Add MoveVM, Hypercore, etc.
-- Schema contract enforced in VM-specific unified layers
--
-- NOTE: Current production approach uses VM-specific outputs instead:
--   1. Create required outputs by VM: outputs/evm/, outputs/movevm/
--   2. Combine outputs: outputs/all/ (unions VM-specific outputs)
--   3. App-specific models: outputs/stablecoins/, outputs/apps/ (consume from combined outputs)
-- This allows independent scaling by VM type and more flexible schema alignment

with unified_blocks as (
    -- Union all VM-specific unified tables (schemas aligned in VM-specific unified layers)
    -- Reference: chains/evm/all/fact_evm_blocks.sql
    select * from {{ ref("fact_evm_blocks") }}
    {% if is_incremental() %}
        where block_timestamp >= dateadd(day, -3, (select max(block_timestamp) from {{ this }}))
    {% endif %}
    
    -- Future: Add MoveVM
    -- UNION ALL
    -- Reference: chains/movevm/all/fact_movevm_blocks.sql
    -- select * from GOLD.UNIFIED.fact_movevm_blocks
    -- where block_timestamp >= dateadd(day, -3, (select max(block_timestamp) from GOLD.UNIFIED.fact_blocks))
    
    -- Future: Add Hypercore
    -- UNION ALL
    -- Reference: chains/hypercore/all/fact_hypercore_blocks.sql
    -- select * from GOLD.UNIFIED.fact_hypercore_blocks
    -- where block_timestamp >= dateadd(day, -3, (select max(block_timestamp) from GOLD.UNIFIED.fact_blocks))
)

select * from unified_blocks

