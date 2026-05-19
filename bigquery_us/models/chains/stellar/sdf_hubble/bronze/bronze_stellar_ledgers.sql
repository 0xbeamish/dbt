{#
    BRONZE: reads raw_stellar_ledgers (view → crypto-stellar.crypto_stellar.history_ledgers).
    The RAW view is zero-storage; BigQuery's planner inlines its SQL into this
    model's plan, so the partition-pruning predicate below pushes through to
    the underlying TIMESTAMP partition column.

    Source partition: closed_at TIMESTAMP MONTH (75 GB total).
    3-day filter on closed_at scans ~1.4 MB (verified via dry-run).
#}

{% set lookback_days = get_lookback_days() %}
{% set bootstrap_days = var('bootstrap_days', 7) %}
{% set max_anchor = get_max_timestamp(this, 'closed_at_date', partition_filter_lookback_days=90) %}

{# unique_key is documentation-only — dbt-bigquery insert_overwrite replaces
   whole partitions and never consults the key. #}
{{ config(
    materialized="incremental",
    incremental_strategy="insert_overwrite",
    partition_by={"field": "closed_at_date", "data_type": "date"},
    cluster_by=["sequence"],
    unique_key="sequence",
    require_partition_filter=true,
    maximum_bytes_billed=10737418240
) }}

with src as (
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
        current_timestamp() as ingested_at
    from {{ ref("raw_stellar_ledgers") }}
    {% if max_anchor and is_incremental() %}
    where closed_at >= timestamp_sub(timestamp(date '{{ max_anchor }}'), interval {{ lookback_days }} day)
    {% else %}
    where closed_at >= timestamp_sub(current_timestamp(), interval {{ bootstrap_days }} day)
    {% endif %}
)
select
    sequence,
    ledger_hash,
    previous_ledger_hash,
    closed_at,
    closed_at_date,
    transaction_count,
    successful_transaction_count,
    failed_transaction_count,
    operation_count,
    tx_set_operation_count,
    total_coins,
    fee_pool,
    base_fee,
    base_reserve,
    max_tx_set_size,
    soroban_fee_write_1kb,
    protocol_version,
    total_byte_size_of_bucket_list,
    total_byte_size_of_live_soroban_state,
    node_id,
    signature,

    -- Chain-attribution universals
    'stellar' as chain,
    'stellar' as vm_type,
    to_hex(md5(concat('stellar', '|', 'stellar'))) as artemis_chain_id,
    'sdf_hubble' as source_system,

    cast(sequence as string) as source_unique_id,
    to_hex(md5(array_to_string([
        cast(sequence as string),
        coalesce(ledger_hash, ''),
        cast(coalesce(transaction_count, 0) as string),
        cast(coalesce(operation_count, 0) as string),
        cast(coalesce(total_coins, 0) as string),
        cast(coalesce(fee_pool, 0) as string)
    ], '|'))) as source_row_hash,

    ingested_at,
    current_timestamp() as updated_at
from src
