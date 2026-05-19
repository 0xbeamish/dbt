{#
    RAW (view): pure projection of crypto-stellar.crypto_stellar.history_ledgers.
    Zero storage cost, zero scheduled compute. BigQuery's planner inlines the
    view's SQL into the calling query's plan, so a partition-pruning predicate
    applied at Bronze pushes through to the underlying table's `closed_at`
    partition column. Verified via dry-run: 4.5 GB through-view scan matches
    direct-source scan exactly.

    Source partition: closed_at TIMESTAMP MONTH (75 GB total).
#}

{{ config(materialized='view') }}

select
    sequence,
    ledger_hash,
    previous_ledger_hash,
    closed_at,
    date(closed_at) as closed_at_date,
    transaction_count,
    operation_count,
    tx_set_operation_count,
    successful_transaction_count,
    failed_transaction_count,
    total_coins,
    fee_pool,
    base_fee,
    base_reserve,
    max_tx_set_size,
    protocol_version,
    soroban_fee_write_1kb,
    total_byte_size_of_bucket_list,
    total_byte_size_of_live_soroban_state,
    node_id,
    signature,
    batch_id,
    batch_run_date,
    batch_insert_ts
from {{ source("CRYPTO_STELLAR", "history_ledgers") }}
