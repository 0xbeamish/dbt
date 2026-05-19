{#
    Gold view over bronze_stellar_transactions. Columns inlined.
    Stellar-specific fee columns (fee_charged, inclusion_fee_charged,
    resource_fee, non_refundable_/refundable_resource_fee_charged,
    rent_fee_charged) carry through; no force-fit gas_used / gas_price.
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
    account,
    account_muxed,
    account_sequence,
    fee_account,
    fee_account_muxed,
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
    successful,
    transaction_result_code,
    memo_type,
    memo,
    time_bounds,
    ledger_bounds,
    inner_transaction_hash,
    min_account_sequence,
    min_account_sequence_age,
    min_account_sequence_ledger_gap,
    extra_signers,
    tx_signers,
    is_soroban,
    additional_chain_metadata,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    source_unique_id,
    source_row_hash,
    ingested_at,
    updated_at
from {{ ref('bronze_stellar_transactions') }}
