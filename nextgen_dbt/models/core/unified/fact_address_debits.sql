{{ config(
    alias="fact_address_debits",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "trace_index", "chain", "address", "contract_address"],
    incremental_strategy="merge",
    snowflake_warehouse="ETHEREUM_LG",
    enabled=false
) }}

-- GOLD.UNIFIED: Address debit flows (outbound transfers)
-- Tracks all value flowing OUT OF addresses across all EVM chains
-- Operates on unified transfers table

select
    block_timestamp,
    block_date,  -- Carry forward block_date for optimized joins and clustering
    block_number,
    transaction_hash,
    transaction_index,
    event_index,
    trace_index,
    from_address as address,
    contract_address,
    amount_raw as debit_raw,
    amount_native as debit_native,
    amount_usd as debit_usd,
    token_symbol,
    transfer_type,
    chain,
    vm_type,
    chain_id,  -- EIP-155 chain ID (e.g., 'eip155:1') for future-proofing
    source_system,
    ingested_at
from {{ ref("fact_transfers") }}
where lower(from_address) not in (
    lower('0x0000000000000000000000000000000000000000'),  -- Burn address
    lower('T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'),  -- Tron null address
    lower('system')  -- System address
)
    and amount_raw > 0
    and block_date < to_date(sysdate())  -- Exclude today (incomplete data)
{% if is_incremental() %}
    and block_date >= dateadd(day, -3, (select max(block_date) from {{ this }}))
{% endif %}

