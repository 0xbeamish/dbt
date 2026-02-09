{{ config(snowflake_warehouse="SEI_LG", materialized="incremental", unique_key=["transaction_hash", "event_index"]) }}

-- NOTE: Cosmos transfers removed - Sei no longer uses Cosmos/WASM, only EVM.
select
    et.block_timestamp,
    et.block_number,
    et.event_index,
    et.transaction_hash,
    et.contract_address,
    et.from_address,
    et.to_address,
    et.amount_raw,
    et.amount_native,
    et.amount,
    et.price
from {{ ref('fact_sei_evm_token_transfers') }} et
where lower(et.contract_address) in (
    select lower(contract_address)
    from {{ ref('fact_sei_token_contracts') }}
)
{% if is_incremental() %}
    and et.block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
{% endif %}
