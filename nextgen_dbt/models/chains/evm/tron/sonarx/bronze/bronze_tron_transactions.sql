{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_TRON_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TRON_MEDIUM', 'NEXTGEN_TRON_2XL')],
    database="BRONZE",
    schema="TRON"
) }}

{# Bronze layer: SonarX normalization for Tron transactions
   - Map SonarX dual-format addresses to EVM (0x) format for nextgen compatibility
   - from_address = COALESCE(evm_from_address, evm_owner_address) — tx initiator
   - to_address = COALESCE(evm_to_address, evm_receiver_address, evm_contract_address) — recipient/target
   - SonarX provides pre-calculated VALUE (TRX) and FEE (TRX) — no Wei conversion needed
   - Tron uses Energy/Bandwidth instead of gas — gas fields NULL-padded
   - Pack Tron-specific fields (contract_type, receipt, energy, etc.) into additional_chain_metadata
#}

with raw_transactions as (
    select * from {{ ref("raw_tron_transactions") }}
    where {{ build_date_cte_filter(date_column='datetime', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'tron'
        and is_current = true
)

select
    rt.block_number::number(38,0) as block_number,
    rt.datetime::timestamp_ntz as block_timestamp,
    rt.datetime::date as block_date,
    lower(rt.transaction_hash)::varchar(16777216) as transaction_hash,
    {# Map from_address: tx initiator (prefer evm_from_address, fall back to evm_owner_address) #}
    lower(coalesce(rt.evm_from_address, rt.evm_owner_address))::varchar(16777216) as from_address,
    {# Map to_address: recipient/target (prefer evm_to_address, fall back to receiver/contract) #}
    lower(coalesce(rt.evm_to_address, rt.evm_receiver_address, rt.evm_contract_address))::varchar(16777216) as to_address,
    {# origin_function_signature: extract 4-byte function selector from parameter_value:data
       for TriggerSmartContract transactions. raw_data_hex is protobuf (NOT EVM calldata).
       parameter_value:data contains the actual ABI-encoded calldata for smart contract calls.
       Non-smart-contract types (TransferContract, etc.) have no EVM calldata → NULL. #}
    case
        when rt.contract_type = 'TriggerSmartContract'
             and length(rt.parameter_value:data::varchar) >= 8
        then '0x' || left(rt.parameter_value:data::varchar, 8)
        else null
    end::varchar(16777216) as origin_function_signature,
    {# SonarX provides VALUE in TRX units (already divided by 1e6) #}
    rt.value::float as value,
    coalesce(rt.source_value::varchar, '0') as value_precise_raw,
    coalesce(rt.value::varchar, '0') as value_precise,
    {# SonarX provides FEE in TRX units (already divided by 1e6) #}
    rt.fee::float as tx_fee,
    coalesce(rt.source_fee::varchar, '0') as tx_fee_precise,
    {# tx_succeeded: based on INFO_RESULT #}
    (rt.info_result = 'SUCCESS')::boolean as tx_succeeded,
    {# Tron has no numeric tx_type; use contract_type string mapped to a category #}
    null::number(38,0) as tx_type,
    null::number(38,0) as nonce,
    rt.transaction_index::number(38,0) as transaction_index,
    {# input_data: EVM calldata from parameter_value:data for TriggerSmartContract.
       raw_data_hex is the protobuf-serialized transaction envelope, NOT EVM calldata.
       For non-smart-contract types, input_data is NULL (no EVM equivalent). #}
    case
        when rt.contract_type = 'TriggerSmartContract'
             and length(rt.parameter_value:data::varchar) > 0
        then '0x' || rt.parameter_value:data::varchar
        else null
    end::varchar(16777216) as input_data,
    {# Tron does not use gas pricing — NULL-pad gas fields #}
    null::float as gas_price,
    null::float as effective_gas_price,
    null::number(38,0) as gas_used,
    null::number(38,0) as gas_limit,
    null::number(38,0) as cumulative_gas_used,
    null::float as max_fee_per_gas,
    null::float as max_priority_fee_per_gas,
    {# receipt_contract_address: only populated for contract creation transactions.
       For CreateSmartContract, evm_contract_address IS the newly deployed contract. #}
    case
        when rt.contract_type = 'CreateSmartContract'
        then lower(rt.evm_contract_address)
        else null
    end::varchar(16777216) as receipt_contract_address,
    {# Pack Tron-specific transaction data into additional_chain_metadata
       All source columns not mapped to standard Bronze schema are preserved here.
       Domains: tron_transaction_data, tron_receipt, tron_addresses, tron_execution,
                tron_staking, tron_assets, tron_reference #}
    object_construct_keep_null(
        'tron_transaction_data', object_construct_keep_null(
            'contract_type', rt.contract_type,
            'info_result', rt.info_result,
            'info_result_message', rt.info_result_message,
            'fee_limit_trx', rt.fee_limit,
            'source_fee_limit', rt.source_fee_limit,
            'price_fee', rt.price_fee,
            'usd_fee', rt.usd_fee,
            'usd_value', rt.usd_value,
            'permission_id', rt.permission_id,
            'type_url', rt.type_url,
            'block_hash', rt.block_hash
        ),
        'tron_receipt', rt.receipt,
        'tron_addresses', object_construct_keep_null(
            'trx_owner_address', rt.trx_owner_address,
            'trx_from_address', rt.trx_from_address,
            'trx_to_address', rt.trx_to_address,
            'trx_contract_address', rt.trx_contract_address,
            'trx_receiver_address', rt.trx_receiver_address,
            'evm_contract_creator_address', rt.evm_contract_creator_address,
            'trx_contract_creator_address', rt.trx_contract_creator_address,
            'evm_account_address', rt.evm_account_address
        ),
        'tron_execution', object_construct_keep_null(
            'info_contract_result', rt.info_contract_result,
            'ret', rt.ret,
            'signature', rt.signature,
            'scripts', rt.scripts,
            'parameter_value', rt.parameter_value,
            'raw_data_hex', rt.raw_data_hex
        ),
        'tron_staking', object_construct_keep_null(
            'withdraw_amount', rt.withdraw_amount,
            'withdraw_expire_amount', rt.withdraw_expire_amount,
            'unfreeze_amount', rt.unfreeze_amount,
            'cancel_unfreezev2_amount', rt.cancel_unfreezev2_amount,
            'exchange_received_amount', rt.exchange_received_amount
        ),
        'tron_assets', object_construct_keep_null(
            'asset_name_hex', rt.asset_name_hex,
            'token_address', rt.token_address,
            'asset_issue_id', rt.asset_issue_id
        ),
        'tron_reference', object_construct_keep_null(
            'expiration', rt.expiration,
            'ref_block_bytes', rt.ref_block_bytes,
            'ref_block_hash', rt.ref_block_hash,
            'ref_block_num', rt.ref_block_num,
            'transaction_timestamp', rt.transaction_timestamp,
            'data', rt.data
        )
    ) as additional_chain_metadata,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'sonarx' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    md5(concat_ws('|',
        coalesce(lower(coalesce(rt.evm_from_address, rt.evm_owner_address)), ''),
        coalesce(lower(coalesce(rt.evm_to_address, rt.evm_receiver_address, rt.evm_contract_address)), ''),
        coalesce(rt.value::varchar, ''),
        coalesce(rt.fee::varchar, ''),
        coalesce(rt.source_fee::varchar, ''),
        coalesce(rt.contract_type, ''),
        coalesce(rt.info_result, '')
    )) as source_row_hash
from raw_transactions rt
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
