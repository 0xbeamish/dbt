{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key='transaction_hash',
    cluster_by=['block_date'],
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    tags=['stellar', 'nextgen-stellar', 'stellar_facts'],
    group='stellar',
    pre_hook=[
        "{{ refresh_iceberg_table('gold_stellar_transactions_iceberg') }}",
        "{{ create_iceberg_table('gold_stellar_transactions_iceberg') }}",
        "{{ refresh_iceberg_table_execute('gold_stellar_transactions_iceberg') }}"
    ]
) }}

{#
    Nextgen Stellar transactions — one row per signed tx envelope. Carries
    Soroban fee accounting (fee_charged + resource_fee + non_refundable +
    refundable + rent breakdown) + is_soroban discriminator. Lands at
    GOLD.STELLAR.gold_stellar_transactions.

    Reads the iceberg-federated source LEGACY_PROD.gold_stellar_transactions_iceberg
    (Parquet + metadata produced by bigquery_us/models/staging/stellar/gold_stellar_transactions_iceberg.sql
    in gs://artemis-biglake-us) via the SF iceberg stage. No intermediate
    consumer layer.
#}

select
    block_timestamp,
    block_date,
    block_number,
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
from {{ source('LEGACY_PROD', 'gold_stellar_transactions_iceberg') }}
{% if is_incremental() %}
{# Reviewer flag PR #4591 finding #2: embedded `(select max(...) from {{ this }})` is opaque to Snowflake's pruner. Use parse-time
   literal substitution via get_max_block_timestamp(this, 'block_timestamp') so the WHERE clause emits a concrete value the pruner can use. #}
{%- set _max_ts = get_max_block_timestamp(this, 'block_timestamp') -%}
{% if _max_ts is not none %}
where block_timestamp >= dateadd('day', -3, '{{ _max_ts }}'::timestamp_ntz)
{% endif %}
{% endif %}
