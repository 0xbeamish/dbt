{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key='block_number',
    cluster_by=['block_date'],
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    tags=['stellar', 'nextgen-stellar', 'stellar_facts'],
    group='stellar',
    pre_hook=[
        "{{ refresh_iceberg_table('gold_stellar_ledgers_iceberg') }}",
        "{{ create_iceberg_table('gold_stellar_ledgers_iceberg') }}",
        "{{ refresh_iceberg_table_execute('gold_stellar_ledgers_iceberg') }}"
    ]
) }}

{#
    Nextgen Stellar ledgers (chain-head primitive, ~5–6s cadence). Gold layer
    of the medallion — lands at GOLD.STELLAR.gold_stellar_ledgers. Single-chain
    family today, so no cross-chain `_all/fact_*` wrapper; downstream consumers
    ref this model directly by `gold_stellar_ledgers`. Reintroduce a `_all/`
    layer with cross-chain `fact_*` aliasing if Stellar grows to a multi-chain
    family.

    Reads the iceberg-federated source directly:
      BQ producer at bigquery_us/models/staging/stellar/gold_stellar_ledgers_iceberg.sql
      writes Parquet + metadata to gs://artemis-biglake-us → SF iceberg stage
      (artemis_bigquery_us_iceberg_stage) → LEGACY_PROD.gold_stellar_ledgers_iceberg.

    Pre-hook trio handles iceberg metadata refresh; no intermediate
    SF-consumer layer.
#}

select
    block_number,
    block_hash,
    block_timestamp,
    block_date,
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
from {{ source('LEGACY_PROD', 'gold_stellar_ledgers_iceberg') }}
{% if is_incremental() %}
{# Reviewer flag PR #4591 finding #2: embedded `(select max(...) from {{ this }})` is opaque to Snowflake's pruner. Use parse-time
   literal substitution via get_max_block_timestamp(this, 'block_timestamp') so the WHERE clause emits a concrete value the pruner can use. #}
{%- set _max_ts = get_max_block_timestamp(this, 'block_timestamp') -%}
{% if _max_ts is not none %}
where block_timestamp >= dateadd('day', -3, '{{ _max_ts }}'::timestamp_ntz)
{% endif %}
{% endif %}
