{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'datetime')
    ],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_TRON_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TRON_MEDIUM', 'NEXTGEN_TRON_2XL')],
    database="RAW",
    schema="TRON"
) }}

{# RAW layer: Extract all 55 columns AS-IS from SonarX TRANSACTIONS view
   - Type casting only, no transforms, no NULL-padding, no renames
   - SonarX provides both EVM (0x) and TRX (T-prefix) format addresses
   - VARIANT columns (RECEIPT, SIGNATURE, RET, PARAMETER_VALUE, etc.) kept as-is
   - DATE_CREATED/DATE_UPDATED are SonarX audit columns
#}

with source_data as (
    select
        block_number::number(38,0) as block_number,
        timestamp::number(38,0) as timestamp,
        datetime::timestamp_ntz as datetime,
        block_hash::varchar(16777216) as block_hash,
        transaction_index::number(38,0) as transaction_index,
        transaction_hash::varchar(16777216) as transaction_hash,
        contract_type::varchar(16777216) as contract_type,
        evm_owner_address::varchar(16777216) as evm_owner_address,
        trx_owner_address::varchar(16777216) as trx_owner_address,
        evm_contract_address::varchar(16777216) as evm_contract_address,
        trx_contract_address::varchar(16777216) as trx_contract_address,
        evm_receiver_address::varchar(16777216) as evm_receiver_address,
        trx_receiver_address::varchar(16777216) as trx_receiver_address,
        evm_from_address::varchar(16777216) as evm_from_address,
        trx_from_address::varchar(16777216) as trx_from_address,
        evm_to_address::varchar(16777216) as evm_to_address,
        trx_to_address::varchar(16777216) as trx_to_address,
        evm_contract_creator_address::varchar(16777216) as evm_contract_creator_address,
        trx_contract_creator_address::varchar(16777216) as trx_contract_creator_address,
        evm_account_address::varchar(16777216) as evm_account_address,
        info_contract_result::variant as info_contract_result,
        info_result::varchar(16777216) as info_result,
        info_result_message::varchar(16777216) as info_result_message,
        source_value::number(38,0) as source_value,
        value::float as value,
        usd_value::float as usd_value,
        source_fee::number(38,0) as source_fee,
        fee::float as fee,
        usd_fee::float as usd_fee,
        price_fee::float as price_fee,
        fee_limit::float as fee_limit,
        source_fee_limit::number(38,0) as source_fee_limit,
        receipt::variant as receipt,
        expiration::number(38,0) as expiration,
        ref_block_bytes::varchar(16777216) as ref_block_bytes,
        ref_block_hash::varchar(16777216) as ref_block_hash,
        transaction_timestamp::number(38,0) as transaction_timestamp,
        type_url::varchar(16777216) as type_url,
        signature::variant as signature,
        ret::variant as ret,
        raw_data_hex::varchar(16777216) as raw_data_hex,
        parameter_value::variant as parameter_value,
        permission_id::number(38,0) as permission_id,
        scripts::variant as scripts,
        ref_block_num::number(38,0) as ref_block_num,
        data::varchar(16777216) as data,
        withdraw_amount::variant as withdraw_amount,
        withdraw_expire_amount::variant as withdraw_expire_amount,
        unfreeze_amount::variant as unfreeze_amount,
        exchange_received_amount::variant as exchange_received_amount,
        cancel_unfreezev2_amount::variant as cancel_unfreezev2_amount,
        asset_name_hex::varchar(16777216) as asset_name_hex,
        token_address::varchar(16777216) as token_address,
        asset_issue_id::varchar(16777216) as asset_issue_id,
        date_created::timestamp_ntz as date_created,
        date_updated::timestamp_ntz as date_updated,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("SONARX_TRON", "TRANSACTIONS") }}
)

select *
from source_data
where {{ build_date_cte_filter(
    date_column='datetime',
    lookback_days=lookback_days
) }}
