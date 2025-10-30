{{ config(
    snowflake_warehouse="SOLANA_XLG",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_predicates = [
        "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -2, sysdate())"
    ]
) }}

with prices as ({{get_multiple_coingecko_price_with_latest("solana")}})
, token_transfers as (
    select
        block_timestamp
        , block_id as block_number
        , tx_id as transaction_hash
        , index as event_index
        , mint as contract_address
        , tx_from as from_address
        , tx_to as to_address
        , null as amount_raw
        , amount as amount_native
    from {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
    {% if is_incremental() %}
        where block_timestamp >= (select dateadd('day', -1, max(block_timestamp)) from {{ this }})
    {% endif %}
    union all
     select
        block_timestamp
        , block_id as block_number
        , tx_id as transaction_hash
        , index || '.' || inner_index as event_index
        , mint as contract_address
        , '1nc1nerator11111111111111111111111111111111' as from_address
        , token_account as to_address
        , mint_amount as amount_raw
        , mint_amount / pow(10, decimal) as amount_native
    from {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_mint_actions') }}
    where succeeded = TRUE
    {% if is_incremental() %}
        and block_timestamp >= (select dateadd('day', -1, max(block_timestamp)) from {{ this }})
    {% endif %}
    union all
    select
        block_timestamp
        , block_id as block_number
        , tx_id as transaction_hash
        , index || '.' || inner_index as event_index
        , mint as contract_address
        , token_account as from_address
        , '1nc1nerator11111111111111111111111111111111' as to_address
        , burn_amount as amount_raw
        , burn_amount /pow(10, decimal) as amount_native
    from {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_burn_actions') }}
    where succeeded = TRUE
    {% if is_incremental() %}
        and block_timestamp >= (select dateadd('day', -1, max(block_timestamp)) from {{ this }})
    {% endif %}
)
select
    token_transfers.block_timestamp
    , token_transfers.block_number
    , token_transfers.transaction_hash
    , transactions.tx_index as transaction_index
    , token_transfers.event_index
    , token_transfers.contract_address
    , token_transfers.from_address
    , token_transfers.to_address
    , coalesce(amount_raw, amount_native * pow(10, decimals)) as amount_raw
    , amount_native
    , amount_native * prices.price as amount
    , prices.price
from token_transfers
left join {{ source('SOLANA_FLIPSIDE', 'fact_transactions') }} transactions
    on token_transfers.transaction_hash = transactions.tx_id
left join prices
    on token_transfers.block_timestamp::date = prices.date
    and lower(token_transfers.contract_address) = lower(prices.contract_address)
where
    1=1
    {% if is_incremental() %}
        and transactions.block_timestamp >= (select dateadd('day', -1, max(block_timestamp)) from {{ this }})
    {% endif %}
