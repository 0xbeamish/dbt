{{
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "event_index"],
        snowflake_warehouse="BALANCES_XL",
    )
}}

with
    token_transfers as (
        select
            t.block_timestamp
            , t.block_id as block_number
            , t.tx_hash as transaction_hash
            , nonce as transaction_index
            , row_number() over (partition by t.tx_hash order by ez_token_transfers_id) as event_index
            , t.contract_address
            -- burn.address is dummy address not supported by near
            , lower(coalesce(t.from_address, 'system')) as from_address
            , lower(coalesce(t.to_address, 'system')) as to_address
            , TRY_TO_DECIMAL(t.amount_raw)::float as amount_raw
            , t.amount as amount_native
            , t.amount_usd as amount
            , t.token_price as price
        from {{ source('NEAR_FLIPSIDE', 'ez_token_transfers') }} t
        left join {{ source('NEAR_FLIPSIDE', 'fact_transactions') }} using(tx_hash)
        where transfer_action in ('ft_transfer', 'ft_mint', 'ft_burn')
        {% if is_incremental() %}
            and t.block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    )
select
    block_timestamp
    , block_number
    , transaction_hash
    , event_index
    , contract_address
    , from_address
    , to_address
    , amount_raw
    , amount_native
    , amount
    , price
from token_transfers
