{#
    RAW (view): projection of crypto-stellar.crypto_stellar.history_transactions.
    Source partition: batch_run_date DATETIME MONTH (42 TB total).

    XDR blob columns (tx_envelope/tx_result/tx_meta/tx_fee_meta) are dropped
    here — heavy, not needed for analytics. Re-add via a separate view if
    XDR decoding becomes a requirement.

    The view exposes BOTH batch_run_date (for partition pruning) AND closed_at
    (for analytical filtering). Bronze filters on both for defense-in-depth.
#}

{{ config(materialized='view') }}

select
    transaction_hash,
    id as transaction_id,
    ledger_sequence,
    closed_at,
    date(closed_at) as closed_at_date,
    account,
    account_muxed,
    fee_account,
    fee_account_muxed,
    account_sequence,
    max_fee,
    new_max_fee,
    fee_charged,
    inclusion_fee_bid,
    inclusion_fee_charged,
    resource_fee,
    resource_fee_refund,
    non_refundable_resource_fee_charged,
    refundable_resource_fee_charged,
    rent_fee_charged,
    refundable_fee,
    soroban_resources_instructions,
    soroban_resources_read_bytes,
    soroban_resources_write_bytes,
    soroban_resources_disk_read_bytes,
    operation_count,
    created_at,
    memo_type,
    memo,
    time_bounds,
    ledger_bounds,
    successful,
    transaction_result_code,
    inner_transaction_hash,
    min_account_sequence,
    min_account_sequence_age,
    min_account_sequence_ledger_gap,
    extra_signers,
    tx_signers,
    soroban_resources_archived_entries,
    batch_id,
    batch_run_date,
    batch_insert_ts
from {{ source("CRYPTO_STELLAR", "history_transactions") }}
