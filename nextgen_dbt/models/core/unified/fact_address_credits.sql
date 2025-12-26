{{ config(
    alias="fact_address_credits",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "trace_index", "artemis_chain_id", "address", "contract_address"],
    incremental_strategy="merge",
    snowflake_warehouse="ETHEREUM_LG",
    enabled=false
) }}

-- CORE.UNIFIED: Cross-VM address credit flows (inbound transfers)
-- ⚠️ NOT IN PRODUCTION YET - Currently disabled, placeholder for future cross-VM analytics
--
-- FUTURE IMPLEMENTATION: This model will become a UNION ALL of VM-specific outputs:
--   select * from {{ ref("fact_evm_address_credits") }}  -- from core/evm/
--   union all
--   select * from {{ ref("fact_movevm_address_credits") }}  -- from core/movevm/
--   union all
--   select * from {{ ref("fact_hypercore_address_credits") }}  -- from core/hypercore/
--
-- CURRENT APPROACH: Use VM-specific outputs directly (core/evm/, core/movevm/, etc.)
--   - VM-specific outputs allow independent scaling by VM type
--   - Combining outputs provides more flexibility than unified base tables
--   - App-specific models consume from combined outputs when this is enabled
--
-- Purpose: Track all inbound value flows to addresses across all VM types
-- Input: Will union fact_evm_address_credits + fact_movevm_address_credits + etc. (from core/<vm>/)

select
    block_timestamp,
    block_date,  -- Carry forward block_date for optimized joins and clustering
    block_number,
    transaction_hash,
    transaction_index,
    event_index,
    trace_index,
    to_address as address,
    contract_address,
    amount_raw as credit_raw,
    amount_native as credit_native,
    amount_usd as credit_usd,
    token_symbol,
    transfer_type,
    chain,
    vm_type,
    chain_id,  -- EIP-155 chain ID (e.g., 'eip155:1') for future-proofing
    source_system,
    ingested_at
from {{ ref("fact_transfers") }}
where lower(to_address) not in (
    lower('0x0000000000000000000000000000000000000000'),  -- Burn address
    lower('T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'),  -- Tron null address
    lower('system')  -- System address
)
    and amount_raw > 0
    and block_date < to_date(sysdate())  -- Exclude today (incomplete data)
{% if is_incremental() %}
    and block_date >= dateadd(day, -3, (select max(block_date) from {{ this }}))
{% endif %}

