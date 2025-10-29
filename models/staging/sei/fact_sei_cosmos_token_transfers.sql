{{ config(snowflake_warehouse="SEI_LG", materialized="incremental", unique_key=["transaction_hash", "event_index"]) }}

with 
    prices as ({{get_multiple_coingecko_price_with_latest('sei')}})
    , contract_addresses as (
        select 
            distinct 
            contract_address,
            symbol,
            decimals
        from prices
    )
    , token_transfers AS (
        select 
            block_number
            , block_timestamp
            , transaction_hash
            , message_index as transaction_index
            , event_index
            , event_type
            , case when ibc_in_transfers.transaction_hash is null then coalesce(from_address, '0x0000000000000000000000000000000000000000') else '0x0000000000000000000000000000000000000000' end as from_address
            , case when ibc_out_transfers.transaction_hash is null then coalesce(to_address, '0x0000000000000000000000000000000000000000') else '0x0000000000000000000000000000000000000000' end as to_address
            , amount_raw::float as amount_raw
            , contract_address
        from {{ref("fact_sei_wasm_decoded_transfers")}}
        left join {{ref("fact_sei_ibc_transfers_in")}} ibc_in_transfers using(transaction_hash, message_index)
        left join {{ref("fact_sei_ibc_transfers_out")}} ibc_out_transfers using(transaction_hash, message_index)
        {% if is_incremental() %}
            where block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    )
SELECT
    block_timestamp
    , block_number
    , transaction_hash
    , transaction_index
    , event_index
    , from_address
    , to_address
    , lower(token_transfers.contract_address) as contract_address
    , amount_raw
    , amount_raw / pow(10, contract_addresses.decimals) as amount_native
    , amount_native * prices.price as amount
    , prices.price as price
FROM token_transfers
left join contract_addresses
    on token_transfers.contract_address = contract_addresses.contract_address
left join prices
    on token_transfers.block_timestamp::date = prices.date
    and token_transfers.contract_address = prices.contract_address
where amount_raw > 0