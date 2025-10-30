{{
    config(
        materialized="incremental",
        unique_key=["address", "tx_id", "contract_address", "index"],
        snowflake_warehouse="SOLANA_XLG",
        on_schema_change="append_new_columns",
        incremental_predicates = [
            "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())",
            "DBT_INTERNAL_DEST.address_prefix = DBT_INTERNAL_SOURCE.address_prefix"
        ]
    )
}}
-- Solana Token Balances
with balances as (
    select
        transaction_hash as tx_id,
        block_number as block_id,
        address,
        contract_address,
        amount,
        null as decimals,
        null as amount_unadj,
        index,
        block_timestamp,
        tx_index
    from {{ref('fact_solana_token_balances')}}
    where contract_address <> 'So11111111111111111111111111111111111111112'
        and block_timestamp::date < to_date(sysdate())
        {% if is_incremental() %}
            and block_timestamp >= (
                select dateadd('day', -5, max(block_timestamp)) 
                from {{ this }}
                where contract_address <> 'native_token'
            )
        {% endif %}

    union all
    select  
        transaction_hash as tx_id,
        block_number as block_id,
        address,
        'native_token' as contract_address,
        amount,
        decimals,
        amount_unadj,
        index,
        block_timestamp,
        tx_index
    from {{ref('fact_solana_native_token_balances')}}
    where block_timestamp::date < to_date(sysdate())
        {% if is_incremental() %}
            and block_timestamp >= (
                select dateadd('day', -5, max(block_timestamp)) 
                from {{ this }}
                where contract_address = 'native_token'
                    and tx_index <> -1
            )
        {% endif %}

    union all
    -- Solana Token Balances (Staking)
    select
        sha2(
            hash(stake_pubkey, block_timestamp, 'native_token', post_balance_sol), 512
        ) as tx_id,
        block_id,
        stake_pubkey as address,
        'native_token' as contract_address,
        post_balance_sol as amount,
        9 as decimals,
        post_balance_sol * pow(10, 9) as amount_unadj,
        '0' as index,
        block_timestamp,
        -1 as tx_index
    from {{ source('SOLANA_FLIPSIDE_GOV', 'fact_rewards_staking') }}
    where
        to_date(block_timestamp) < to_date(sysdate())
        {% if is_incremental() %}
            and block_timestamp >= (
                select dateadd('day', -5, max(block_timestamp)) 
                from {{ this }}
                where contract_address = 'native_token'
                    and tx_index = -1
            )
        {% endif %}
)

select 
    tx_id,
    block_id,
    address,
    contract_address,
    amount,
    decimals,
    amount_unadj,
    index,
    block_timestamp,
    tx_index,
    left(address, 2) as address_prefix
from balances
qualify row_number() over (partition by block_timestamp, address, contract_address order by block_id desc, tx_index desc) = 1