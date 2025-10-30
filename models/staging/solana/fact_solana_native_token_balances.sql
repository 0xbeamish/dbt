{{
    config(
        materialized="incremental",
        unique_key=["address", "transaction_hash", "contract_address", "tx_index"],
        snowflake_warehouse="SOLANA_XLG",
        incremental_predicates = [
            "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"
        ]
    )
}}

select
    tx_id as transaction_hash,
    block_id as block_number,
    value:"pubkey"::string as address,
    'solana:5eykt4usfv8p8njdtrepy1vzqkqzkvdp:native' as contract_address,
    post_balances[index]::float / pow(10, 9) as amount,
    9 as decimals,
    post_balances[index]::float as amount_unadj,
    index::string as index,
    block_timestamp,
    tx_index
from {{ source('SOLANA_FLIPSIDE', 'fact_transactions') }}, lateral flatten(input => account_keys)
where succeeded = 'TRUE'
    and to_date(block_timestamp) < to_date(sysdate())
    and post_balances[index] <> pre_balances[index]
    {% if is_incremental() %}
        and block_timestamp
        >= (select dateadd('day', -5, max(block_timestamp)) from {{ this }})
    {% endif %}

