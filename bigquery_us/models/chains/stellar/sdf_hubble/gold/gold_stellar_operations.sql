{#
    Gold view over bronze_stellar_operations. Stellar's per-transaction typed
    operations (payment, path_payment_*, manage_*_offer, change_trust,
    invoke_host_function, etc.) — no EVM analog. Soroban-specific fields
    (contract_id, soroban_function, parameters_decoded) carry through;
    details_json holds op-type-specific payload.
#}

{{ config(
    materialized='view',
    schema='gold_stellar',
    tags=['stellar', 'nextgen-stellar', 'gold'],
    group='stellar'
) }}

select
    closed_at as block_timestamp,
    closed_at_date as block_date,
    ledger_sequence as block_number,
    transaction_hash,
    transaction_id,
    operation_id,
    op_type,
    op_type_string,
    source_account,
    op_source_account_muxed,
    op_account_id,
    txn_account,
    account_muxed,
    from_address,
    from_muxed,
    to_address,
    to_muxed,
    amount,
    asset_code,
    asset_issuer,
    asset_type,
    asset,
    source_amount,
    source_asset_code,
    source_asset_issuer,
    source_asset_type,
    source_max,
    destination_min,
    successful,
    operation_result_code,
    operation_trace_code,
    soroban_function,
    contract_id,
    contract_code_hash,
    soroban_operation_type,
    soroban_address,
    is_soroban,
    details_json,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    source_unique_id,
    source_row_hash,
    ingested_at,
    updated_at
from {{ ref('bronze_stellar_operations') }}
