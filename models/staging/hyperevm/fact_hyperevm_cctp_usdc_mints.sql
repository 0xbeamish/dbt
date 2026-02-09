{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERLIQUID",
        unique_key=["block_timestamp", "transaction_hash", "event_index"]
    )
}}

with cctp_received as (
    select
        block_timestamp
        , transaction_hash
        , nonce
    from {{ ref("fact_hyperevm_cctp_message_received") }}
    {% if is_incremental() %}
        where block_timestamp > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)

, usdc_transfers as (
    select
        block_number
        , block_timestamp
        , transaction_hash
        , event_index
        , from_address
        , to_address
        , contract_address as token_address
        , amount_raw as amount_native
        , amount_native as amount_adjusted
        , amount as amount_usd
        , price as price_usd
        , 6 as decimals
    from {{ ref("fact_hyperevm_token_transfers") }}
    where lower(contract_address) = lower('0xb88339cb7199b77e23db6e890353e22632ba630f') -- native USDC
        and lower(from_address) = lower('0x0000000000000000000000000000000000000000') -- mint
)

select DISTINCT
    m.block_timestamp

    /* matching the bridge schema */
    , null as src_messaging_contract_address
    , null as dst_messaging_contract_address
    , m.block_timestamp as src_block_timestamp
    , null as dst_block_timestamp

    , m.transaction_hash
    , m.transaction_hash as src_transaction_hash
    , null as dst_transaction_hash

    , m.event_index
    , m.event_index as src_event_index
    , null as dst_event_index

    , null as depositor
    , m.to_address as recipient

    , m.amount_native
    , m.amount_adjusted
    , coalesce(m.amount_usd, m.amount_adjusted * 1, 0) as amount_usd

    , null as fee

    , null as origin_token
    , m.token_address as destination_token
    , m.token_address

    , 'arbitrum' as source_chain
    , 'hyperliquid' as destination_chain
    , m.price_usd
    , 'USDC' as source_token_symbol
    , 'USDC' as destination_token_symbol
    , m.decimals
    , 'cctp' as rail
    , 'mint' as direction

from usdc_transfers m
join cctp_received r
  on r.transaction_hash = m.transaction_hash
