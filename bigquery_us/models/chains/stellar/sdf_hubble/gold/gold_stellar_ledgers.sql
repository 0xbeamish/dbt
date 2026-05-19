{#
    Gold view over bronze_stellar_ledgers. Columns inlined — cross-family
    consumers see the universal time-key shape (block_number / block_hash /
    block_timestamp / block_date). Stellar-native names live at Bronze.
    Zero compute cost — pure view.
#}

{{ config(
    materialized='view',
    schema='gold_stellar',
    tags=['stellar', 'nextgen-stellar', 'gold'],
    group='stellar'
) }}

select
    sequence as block_number,
    ledger_hash as block_hash,
    closed_at as block_timestamp,
    closed_at_date as block_date,
    previous_ledger_hash,
    protocol_version,
    total_coins,
    fee_pool,
    base_fee,
    base_reserve,
    max_tx_set_size,
    transaction_count,
    successful_transaction_count,
    failed_transaction_count,
    operation_count,
    tx_set_operation_count,
    soroban_fee_write_1kb,
    total_byte_size_of_bucket_list,
    total_byte_size_of_live_soroban_state,
    node_id,
    signature,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    source_unique_id,
    source_row_hash,
    ingested_at,
    updated_at
from {{ ref('bronze_stellar_ledgers') }}
