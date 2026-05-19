{#
    RAW (view): projection of crypto-stellar.crypto_stellar.enriched_history_operations
    (a redirect view → crypto_stellar_dbt.enriched_history_operations, a real
    table partitioned on closed_at TIMESTAMP MONTH, 25 TB total).

    Curated projection: core identity + universal payment cols + Soroban
    host-function fields + details_json catch-all (already JSON by SDF).
    Op-type-specific cols (trust line flags, claimable balance details,
    liquidity pool reserves, signer keys, etc.) live inside details_json.
#}

{{ config(materialized='view') }}

select
    op_id as operation_id,
    transaction_id,
    transaction_hash,
    ledger_sequence,
    closed_at,
    date(closed_at) as closed_at_date,
    type as op_type,
    type_string as op_type_string,
    op_source_account,
    op_source_account_muxed,
    op_account_id,
    op_account_muxed,
    op_account_muxed_id,
    account as txn_account,
    account_muxed,
    successful,
    `from` as from_address,
    from_muxed,
    `to` as to_address,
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
    `function` as soroban_function,
    contract_id,
    contract_code_hash,
    soroban_operation_type,
    address as soroban_address,
    parameters,
    parameters_decoded,
    operation_result_code,
    operation_trace_code,
    details_json,
    batch_id,
    batch_run_date,
    batch_insert_ts
from {{ source("CRYPTO_STELLAR", "enriched_history_operations") }}
