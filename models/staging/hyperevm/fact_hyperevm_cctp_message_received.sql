{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPEREVM",
        unique_key=["block_timestamp", "transaction_hash", "event_index"]
    )
}}


with ev as (
    select
        block_number,
        block_timestamp,
        transaction_hash,
        transaction_index,
        event_index,
        contract_address,
        topic_data,
        data,
        event_name,
        decoded_log_with_status,
        decoded_log,
        decoded_log_with_status,
        topic_zero,
        event_info
    from {{ ref("fact_hyperevm_decoded_events") }}
    where lower(contract_address) = lower('0x81D40F21F12A8F0E3252Bccb954D722d4c464B64') -- MessageTransmitterV2
        and lower(event_name) in ('messagereceived')
    {% if is_incremental() %}
      and block_timestamp > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)

select
    block_number,
    block_timestamp,
    transaction_hash,
    event_index,
    decoded_log:"caller"::string as nonce,
    decoded_log:"finalityThresholdExecuted"::number as source_domain,
    decoded_log:"messageBody"::string as destination_domain,
    decoded_log:"sender"::string as sender_bytes32,
    decoded_log:"nonce"::string as recipient_bytes32,
    decoded_log:"sourceDomain"::number as message_bytes,
    'hyperevm' as chain,
    'cctp' as rail
from ev