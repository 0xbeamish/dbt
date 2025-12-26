{{ config(
    alias="fact_decoded_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id", "vm_type"],
    incremental_strategy="merge",
    snowflake_warehouse="ETHEREUM_LG",
    enabled=false
) }}

-- CORE.UNIFIED: Cross-VM decoded event logs
-- ⚠️ NOT IN PRODUCTION YET - Currently disabled, placeholder for future cross-VM analytics
--
-- FUTURE IMPLEMENTATION: This model will become a UNION ALL of VM-specific outputs:
--   select * from {{ ref("fact_evm_decoded_events") }}  -- from core/evm/
--   union all
--   select * from {{ ref("fact_movevm_decoded_events") }}  -- from core/movevm/
--   union all
--   select * from {{ ref("fact_hypercore_decoded_events") }}  -- from core/hypercore/
--
-- CURRENT APPROACH: Use VM-specific outputs directly (core/evm/, core/movevm/, etc.)
--   - VM-specific outputs allow independent scaling by VM type
--   - Combining outputs provides more flexibility than unified base tables
--   - App-specific models consume from combined outputs when this is enabled
--
-- Purpose: Single table for all cross-VM decoded events
-- Input: Will union fact_evm_decoded_events + fact_movevm_decoded_events + etc. (from core/<vm>/)

with events as (
    select
        block_number,
        block_timestamp,
        block_date,  -- Use block_date from unified layer for optimized joins and clustering
        transaction_hash,
        transaction_index,
        event_index,
        contract_address,
        topic_zero,
        topics,
        topic_data,
        data,
        tx_to_address,  -- Transaction recipient address (for future investigations)
        tx_from_address,  -- Transaction sender address for USDT Issue/Redeem standardization
        chain,
        vm_type,
        chain_id,  -- EIP-155 chain ID (e.g., 'eip155:1') for native token contract_address construction
        source_system,
        ingested_at,
        source_row_hash,
        array_size(topics) - 1 as indexed_topic_count
    from {{ ref("fact_events") }}
    {% if is_incremental() %}
        where block_timestamp >= dateadd(day, -3, (select max(block_timestamp) from {{ this }}))
    {% endif %}
),

decoded_events as (
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,  -- Carry forward block_date for optimized joins and clustering
        e.transaction_hash,
        e.transaction_index,
        e.event_index,
        e.contract_address,
        e.topic_zero,
        e.topics,
        e.topic_data,
        e.data,
        e.tx_to_address,  -- Transaction recipient address (for future investigations)
        e.tx_from_address,  -- Transaction sender address for USDT Issue/Redeem standardization
        e.chain,
        e.vm_type,
        e.chain_id,  -- Carry forward for future-proofing
        e.source_system,
        e.ingested_at,
        e.source_row_hash,
        -- Event dimension join
        ed.event_name,  -- Event name for USDT Issue/Redeem standardization logic (EVM-specific)
        ed.event_info,
        -- Decode event log via UDF (EVM-specific)
        -- Phase 2+: Add conditional decoding based on vm_type (MoveVM, Hypercore, etc.)
        case
            when e.vm_type = 'evm' then pc_dbt_db.prod.decode_evm_event_log_v5(ed.event_info, e.data, e.topics)
            -- Future: Add MoveVM decode UDF here
            -- when e.vm_type = 'movevm' then pc_dbt_db.prod.decode_movevm_event_log(ed.event_info, e.data, e.topics)
            -- Future: Add Hypercore decode UDF here
            -- when e.vm_type = 'hypercore' then pc_dbt_db.prod.decode_hypercore_event_log(ed.event_info, e.data, e.topics)
            else null
        end as decoded_log_with_status,
        case
            when decoded_log_with_status is not null then decoded_log_with_status[0]
            else null
        end as decoded_log,
        case
            when decoded_log_with_status is not null then decoded_log_with_status[1]::boolean
            else false
        end as decoded_log_status
    from events e
    inner join PC_DBT_DB.PROD.dim_events_silver ed -- TODO: Replace with ref("dim_events_silver") once on main branch
        on e.topic_zero = ed.topic_zero
        and e.indexed_topic_count = ed.indexed_topic_count
        -- Phase 2+: Add vm_type filter to dim_events_silver join if dimension table includes vm_type
        -- and e.vm_type = ed.vm_type
)

select
    *,
    -- Compute is_token_transfer using event_name (cleaner than hardcoded topic hashes)
    -- EVM-specific logic: Includes standard ERC-20 Transfer events (with data check) and USDT Issue/Redeem events
    -- Phase 2+: Add MoveVM, Hypercore, etc. token transfer event logic here
    --
    -- TODO/FUTURE: This conditional logic could be handled by an enhanced dim_events table
    --   that standardizes token transfer detection across EVM (and eventually all VMs).
    --   The dimension table could include flags like is_token_transfer, requires_data_check, etc.
    --   This would centralize the logic and make it easier to maintain as new event types are discovered.
    (
        -- EVM token transfer logic (vm_type = 'evm')
        (
            vm_type = 'evm'
            and (
                (event_name = 'Transfer' and data != '0x')  -- Standard ERC-20 Transfer events (filter out empty data)
                or event_name in ('Issue', 'Redeem')  -- USDT Issue/Redeem events (non-standard mint/burn, EVM-specific)
            )
        )
        -- Future: Add MoveVM token transfer logic here
        -- or (
        --     vm_type = 'movevm'
        --     and event_name = 'CoinTransfer'
        -- )
        -- Future: Add Hypercore token transfer logic here
        -- or (
        --     vm_type = 'hypercore'
        --     and event_name = 'TokenTransfer'
        -- )
    ) as is_token_transfer
from decoded_events

