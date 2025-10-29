{{config(materialized="incremental", snowflake_warehouse="APTOS_LG", unique_key=["transaction_hash", "transfer_index"])}}


with 
token_meta AS (
  SELECT
      LOWER(token_address) AS token_address,
      COALESCE(decimals, 6) AS decimals,    
      symbol
  FROM {{ source('APTOS_FLIPSIDE', 'dim_tokens') }}
)
, prices as ({{get_multiple_coingecko_price_with_latest('aptos')}})
, events AS (
    select 
        t.block_number
        , t.tx_hash as transaction_hash
        , transactions.version as transaction_position
        , t.block_timestamp as transaction_timestamp
        , t.event_index as transfer_index
        , t.account_address as to_address
        , 'sentinel' as from_address
        , t.amount
        , t.token_address as contract_address
        , t.transfer_event
    from {{ source('APTOS_FLIPSIDE', 'fact_transfers') }} t   
    left join {{ source('APTOS_FLIPSIDE', 'fact_transactions') }} transactions using (tx_hash)
    where transfer_event = 'DepositEvent'
        {% if is_incremental() %}
            and block_timestamp > (select dateadd('day', -3, max(transaction_timestamp)) from {{ this }})
        {% endif %}
    union all
    select 
        t.block_number
        , t.tx_hash as transaction_hash
        , transactions.version AS transaction_position
        , t.block_timestamp as transaction_timestamp
        , t.event_index as transfer_index
        , 'sentinel' as to_address
        , t.account_address as from_address
        , t.amount
        , t.token_address as contract_address
        , t.transfer_event
    from {{ source('APTOS_FLIPSIDE', 'fact_transfers') }} t
    left join {{ source('APTOS_FLIPSIDE', 'fact_transactions') }} transactions using (tx_hash)
    where transfer_event = 'WithdrawEvent'
        {% if is_incremental() %}
            and block_timestamp > (select dateadd('day', -3, max(transaction_timestamp)) from {{ this }})
        {% endif %}
    union all
    select 
        block_number
        , tx_hash as transaction_hash
        , version AS transaction_position
        , block_timestamp as transaction_timestamp
        , -1 as transfer_index
        , '0x0000000000000000000000000000000000000000000000000000000000000000' as to_address
        , sender as from_address
        , gas_unit_price as amount
        , '0x1::aptos_coin::AptosCoin' as contract_address
        , 'fee' as transfer_event
    from {{ source('APTOS_FLIPSIDE', 'fact_transactions') }}
    {% if is_incremental() %}
        where block_timestamp > (select dateadd('day', -3, max(transaction_timestamp)) from {{ this }})
    {% endif %}
)

select
    ca.chain_agnostic_id as chain_id
    , 'aptos' as chain_name
    , case 
        when substr(ca.chain_agnostic_id, 0, 7) = 'eip155:' then lower(ca.chain_agnostic_id || ':' || replace(replace(events.contract_address, '0x', ''), '0:', '')) 
        else ca.chain_agnostic_id || ':' || replace(replace(events.contract_address, '0x', ''), '0:', '') 
    end as asset_id
    , events.contract_address
    , ctm.symbol AS asset_symbol

    , events.transaction_hash
    , events.transaction_timestamp
    , events.transaction_position
    , events.transfer_index
    , events.transaction_timestamp::date as date_day
    , events.block_number::number as block_number

    , events.from_address
    , events.to_address

    , events.amount::float as amount_asset_raw
    , events.amount / pow(10, ctm.decimals) AS amount_asset
    , amount_asset * p.price as amount_asset_usd
    , p.price
from events
left join {{ ref("chain_agnostic_ids") }} ca
    on 'aptos' = ca.chain
left join token_meta ctm
    on lower(events.contract_address) = lower(ctm.token_address)
left join prices p
    on lower(events.contract_address) = lower(p.contract_address)
    and events.transaction_timestamp::date = p.date