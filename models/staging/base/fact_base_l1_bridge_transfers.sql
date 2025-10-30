{{
    config(
        materialized="incremental",
        unique_key=["block_timestamp", "tx_hash", "depositor", "recipient", "amount_native", "source_chain", "destination_chain"],
        snowflake_warehouse="ANALYTICS_XL",
    )
}}

with 
l1standardbridge as (
    {{ get_superchain_l1_native_bridges('0x3154Cf16ccdb4C6d922629664174b904d80F2C35', 'base') }}
)
, portalbridge as (
    {{ get_superchain_l1_portal_bridges('0x49048044d57e1c92a77f79988d21fa8faf74e97e', 'base') }}
)
, all_transfers as (
    select * from l1standardbridge
    union all
    select * from portalbridge
)
select 
    block_timestamp
    , tx_hash
    , max_by(event_index, block_timestamp) as event_index
    , depositor
    , recipient
    , amount_native
    , max_by(fee, block_timestamp) as fee
    , max_by(src_token_address, block_timestamp) as src_token_address
    , max_by(dst_token_address, block_timestamp) as dst_token_address
    , source_chain
    , destination_chain
    , max_by(decoded_log, block_timestamp) as decoded_log
    , max_by(event_name, block_timestamp) as event_name
    , max_by(contract_address, block_timestamp) as contract_address
    , max_by(action, block_timestamp) as action
    , max_by(amount_adjusted, block_timestamp) as amount_adjusted
from all_transfers
group by block_timestamp, tx_hash, depositor, recipient, amount_native, source_chain, destination_chain
