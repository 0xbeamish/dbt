{#
    BRONZE: reads raw_stellar_transactions (view → history_transactions).
    Source partition: batch_run_date DATETIME MONTH (NOT closed_at). Total size 42 TB.
    Filter on batch_run_date (primary, for pruning) with +4 day buffer for ingest
    lag, refine on closed_at (for time accuracy). 3-day filter scans ~438 MB
    (verified via dry-run).

    is_soroban discriminator: `coalesce(inclusion_fee_charged, 0) > 0`. Matches
    the legacy `ez_stellar_metrics` convention
    (`countif(inclusion_fee_charged <> 0) as soroban_txns`). Classic txs have
    inclusion_fee_charged = 0; Soroban txs have a non-zero inclusion fee
    component. Soroban-op-level discriminator (`op_type in (24, 25, 26)`) is
    used at bronze_stellar_operations — both should agree on the same txn.
#}

{% set lookback_days = get_lookback_days() %}
{% set bootstrap_days = var('bootstrap_days', 7) %}
{% set max_anchor = get_max_timestamp(this, 'closed_at_date', partition_filter_lookback_days=90) %}
{# Defensive `| int` casts on lookback_days arithmetic below — guards
   against future changes to get_lookback_days() returning None in a context
   where is_incremental() can also be True (today that combo is impossible,
   but the failure mode would be a cryptic Jinja TypeError at compile). #}

{# unique_key is documentation-only — dbt-bigquery insert_overwrite replaces
   whole partitions and never consults the key. #}
{{ config(
    materialized="incremental",
    incremental_strategy="insert_overwrite",
    partition_by={"field": "closed_at_date", "data_type": "date"},
    cluster_by=["transaction_hash"],
    unique_key="transaction_hash",
    require_partition_filter=true,
    maximum_bytes_billed=21474836480
) }}

with src as (
    select
        transaction_hash,
        transaction_id,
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
        current_timestamp() as ingested_at
    from {{ ref("raw_stellar_transactions") }}
    {% if max_anchor and is_incremental() %}
    where batch_run_date >= datetime_sub(datetime(date '{{ max_anchor }}'), interval {{ (lookback_days | int) + 4 }} day)
      and closed_at >= timestamp_sub(timestamp(date '{{ max_anchor }}'), interval {{ lookback_days | int }} day)
    {% else %}
    where batch_run_date >= datetime_sub(current_datetime(), interval {{ (bootstrap_days | int) + 4 }} day)
      and closed_at >= timestamp_sub(current_timestamp(), interval {{ bootstrap_days | int }} day)
    {% endif %}
)
select
    transaction_hash,
    transaction_id,
    ledger_sequence,
    closed_at,
    closed_at_date,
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

    coalesce(inclusion_fee_charged, 0) > 0 as is_soroban,

    to_json_string(struct(
        soroban_resources_archived_entries as archived_entries,
        created_at as source_created_at,
        batch_id,
        batch_run_date
    )) as additional_chain_metadata,

    'stellar' as chain,
    'stellar' as vm_type,
    to_hex(md5(concat('stellar', '|', 'stellar'))) as artemis_chain_id,
    'sdf_hubble' as source_system,
    transaction_hash as source_unique_id,
    to_hex(md5(array_to_string([
        transaction_hash,
        cast(coalesce(fee_charged, 0) as string),
        cast(coalesce(operation_count, 0) as string),
        cast(successful as string),
        coalesce(transaction_result_code, '')
    ], '|'))) as source_row_hash,

    ingested_at,
    current_timestamp() as updated_at
from src
