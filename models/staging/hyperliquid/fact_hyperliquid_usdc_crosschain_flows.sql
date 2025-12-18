{{
  config(
    materialized="incremental",
    snowflake_warehouse="HYPERLIQUID",
    unique_key=["block_timestamp", "transaction_hash", "event_index"],
    incremental_strategy="merge"
  )
}}

with bridge2 as (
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
        , rail
        , direction
    from {{ ref("fact_hyperliquid_bridge_complete_transfers") }}
    {% if is_incremental() %}
        where block_timestamp > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)
, cctp_mints as (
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
        , rail
        , direction
    from {{ ref("fact_hyperevm_cctp_usdc_mints") }}
    {% if is_incremental() %}
        where block_timestamp > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)

select * from bridge2
union all
select * from cctp_mints
