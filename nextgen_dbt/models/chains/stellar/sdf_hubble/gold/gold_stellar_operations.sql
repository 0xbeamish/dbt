{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key='operation_id',
    cluster_by=['block_date'],
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    tags=['stellar', 'nextgen-stellar', 'stellar_facts'],
    group='stellar',
    pre_hook=[
        "{{ refresh_iceberg_table('gold_stellar_operations_iceberg') }}",
        "{{ create_iceberg_table('gold_stellar_operations_iceberg') }}",
        "{{ refresh_iceberg_table_execute('gold_stellar_operations_iceberg') }}"
    ]
) }}

{#
    Nextgen Stellar operations — typed per-tx operations (payment,
    path_payment_*, manage_*_offer, change_trust, invoke_host_function,
    liquidity_pool_*, etc.). No EVM analog — Stellar packs operation
    semantics into the row. details_json holds op-type-specific payload.
    Lands at GOLD.STELLAR.gold_stellar_operations.
#}

select
    block_timestamp,
    block_date,
    block_number,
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
from {{ source('LEGACY_PROD', 'gold_stellar_operations_iceberg') }}
{% if is_incremental() %}
{# Reviewer flag PR #4591 finding #2: embedded `(select max(...) from {{ this }})` is opaque to Snowflake's pruner. Use parse-time
   literal substitution via get_max_block_timestamp(this, 'block_timestamp') so the WHERE clause emits a concrete value the pruner can use. #}
{%- set _max_ts = get_max_block_timestamp(this, 'block_timestamp') -%}
{% if _max_ts is not none %}
where block_timestamp >= dateadd('day', -3, '{{ _max_ts }}'::timestamp_ntz)
{% endif %}
{% endif %}
