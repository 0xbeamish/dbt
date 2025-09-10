{{
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "event_index"],
        snowflake_warehouse="BRIDGE_MD",
    )
}}
with l1_decoded_data as (
    {{ get_decoded_l1_superchain_bridge_events('optimism', '0x99C9fc46f92E8a1c0deC1b1747d010903E884bE1', 'flipside') }}
)
, complete_transactions as (
    select 
        block_timestamp
        , src_messaging_contract_address
        , dst_messaging_contract_address
        , src_block_timestamp
        , dst_block_timestamp
        , transaction_hash
        , src_transaction_hash
        , dst_transaction_hash
        , event_index
        , src_event_index
        , dst_event_index
        , depositor
        , recipient
        , amount_native
        , amount_adjusted
        , amount_usd
        , fee
        , origin_token
        , destination_token
        , token_address
        , source_chain
        , destination_chain
        , price_usd
        , source_token_symbol
        , destination_token_symbol
        , decimals
    from {{ ref('fact_optimism_bridge_complete_transfers') }}
    {% if is_incremental() %}
        where block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)
-- OPTION 1: Using LEFT JOIN with COALESCE to prioritize complete_transactions data
select
    coalesce(ct.block_timestamp, l1.block_timestamp) as block_timestamp,
    coalesce(ct.src_messaging_contract_address, l1.src_messaging_contract_address) as src_messaging_contract_address,
    coalesce(ct.dst_messaging_contract_address, l1.dst_messaging_contract_address) as dst_messaging_contract_address,
    coalesce(ct.src_block_timestamp, l1.src_block_timestamp) as src_block_timestamp,
    coalesce(ct.dst_block_timestamp, l1.dst_block_timestamp) as dst_block_timestamp,
    coalesce(ct.transaction_hash, l1.transaction_hash) as transaction_hash,
    coalesce(ct.src_transaction_hash, l1.src_transaction_hash) as src_transaction_hash,
    coalesce(ct.dst_transaction_hash, l1.dst_transaction_hash) as dst_transaction_hash,
    coalesce(ct.event_index, l1.event_index) as event_index,
    coalesce(ct.src_event_index, l1.src_event_index) as src_event_index,
    coalesce(ct.dst_event_index, l1.dst_event_index) as dst_event_index,
    coalesce(ct.depositor, l1.depositor) as depositor,
    coalesce(ct.recipient, l1.recipient) as recipient,
    coalesce(ct.amount_native, l1.amount_native) as amount_native,
    coalesce(ct.amount_adjusted, l1.amount_adjusted) as amount_adjusted,
    coalesce(ct.amount_usd, l1.amount_usd) as amount_usd,
    coalesce(ct.fee, l1.fee) as fee,
    coalesce(ct.origin_token, l1.origin_token) as origin_token,
    coalesce(ct.destination_token, l1.destination_token) as destination_token,
    coalesce(ct.token_address, l1.token_address) as token_address,
    coalesce(ct.source_chain, l1.source_chain) as source_chain,
    coalesce(ct.destination_chain, l1.destination_chain) as destination_chain,
    coalesce(ct.price_usd, l1.price_usd) as price_usd,
    coalesce(ct.source_token_symbol, l1.source_token_symbol) as source_token_symbol,
    coalesce(ct.destination_token_symbol, l1.destination_token_symbol) as destination_token_symbol,
    coalesce(ct.decimals, l1.decimals) as decimals,
    -- Add a flag to indicate data source for debugging/monitoring
    case when ct.block_timestamp is not null then 'complete_transactions' else 'l1_decoded' end as data_source
from l1_decoded_data l1
left join complete_transactions ct 
    on l1.src_block_timestamp = ct.block_timestamp 
    and l1.src_transaction_hash = ct.src_transaction_hash 
    and l1.src_event_index = ct.src_event_index
