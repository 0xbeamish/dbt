{{ config(materialized="incremental", snowflake_warehouse="SQUADS", unique_key=['transaction_hash', 'transaction_index'],  on_schema_change='append_new_columns') }}


select
    block_timestamp
    , block_id as block_number
    , tx_id as transaction_hash
    , tx_index as transaction_index
    , try_cast(decoded_data:amount::string as number) as amount
    , decoded_data:deposit_record_id::string deposit_record_id
    , case
        when decoded_data:direction::string = 'none' then null
        else decoded_data:direction::string
    end as direction
    , case
        when decoded_data:explanation::string = 'none' then null
        else decoded_data:explanation::string
    end as explanation
    , try_cast(decoded_data:market_cumulative_borrow_interest::string as number) as market_cumulative_borrow_interest
    , try_cast(decoded_data:market_cumulative_deposit_interest::string as number) as market_cumulative_deposit_interest
    , try_cast(decoded_data:market_deposit_balance::string as number) as market_deposit_balance
    , try_cast(decoded_data:market_index::string as number) as market_index
    , try_cast(decoded_data:market_withdraw_balance::string as number) as market_withdraw_balance
    , try_cast(decoded_data:oracle_price::string as number) as oracle_price
    , try_cast(decoded_data:total_deposits_after::string as number) as total_deposits_after
    , try_cast(decoded_data:total_withdraws_after::string as number) as total_withdraws_after
    , try_cast(decoded_data:user_token_amount_after::string as number) as user_token_amount_after
    , case
        when decoded_data:transfer_user::string = 'none' then null
        else decoded_data:transfer_user::string
    end as transfer_user
    , try_cast(decoded_data:ts::string as number) as timestamp
    , case
        when decoded_data:user::string = 'none' then null
        else decoded_data:user::string
    end as user
    , case
        when decoded_data:user_authority::string = 'none' then null
        else decoded_data:user_authority::string
    end as user_authority
    , signers
    , account_keys
    , pre_balances
    , post_balances
    , instructions
    , inner_instructions
    , succeeded
from {{source("PROD", "fact_drift_deposit_records_decoded")}}
where lower(decoded_data:user_authority::string) in (select lower(vault_address) from {{ref("dim_squad_token_accounts")}})
and decoded_data:user_authority::string is not null
{% if is_incremental() %}
    and block_timestamp > (select max(block_timestamp) from {{ this }})
{% endif %}
