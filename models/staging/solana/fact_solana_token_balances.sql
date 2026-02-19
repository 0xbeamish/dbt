{{config(
    materialized="incremental",
    snowflake_warehouse="SOLANA_XLG",
    unique_key=["address", "transaction_hash", "contract_address", "index"],
    incremental_predicates = [
        "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"
    ]
)}}

select
    balances.block_timestamp
    , balances.block_id as block_number
    , balances.tx_id as transaction_hash
    , balances.account_address as address
    , balances.mint as contract_address
    , balances.owner as owner_address
    , balances.pre_balance
    , balances.balance as amount
    , balances.fact_token_balances_id as index
    , coalesce(balances.tx_index, transactions.tx_index) as tx_index
    , balances.inserted_timestamp
    , balances.modified_timestamp
    , balances.succeeded
from {{ source('SOLANA_FLIPSIDE', 'fact_token_balances') }} balances
left join {{ source('SOLANA_FLIPSIDE', 'fact_transactions') }} transactions using(tx_id)
where balances.succeeded = 'TRUE'
{% if is_incremental() %}
    and balances.block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    and transactions.block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
{% endif %}
