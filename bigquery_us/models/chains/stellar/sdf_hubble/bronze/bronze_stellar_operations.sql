{#
    BRONZE: reads raw_stellar_operations (view → enriched_history_operations,
    a redirect to crypto_stellar_dbt.enriched_history_operations partitioned
    on closed_at TIMESTAMP MONTH, 25 TB total).

    3-day closed_at filter scans ~2.06 GB (verified via dry-run).

    is_soroban derived from op_type IN {24 invoke_host_function, 25
    restore_footprint, 26 extend_footprint_ttl}.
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
    cluster_by=["transaction_hash", "op_type"],
    unique_key="operation_id",
    require_partition_filter=true,
    maximum_bytes_billed=21474836480
) }}

with src as (
    select
        operation_id,
        transaction_id,
        transaction_hash,
        ledger_sequence,
        closed_at,
        closed_at_date,
        op_type,
        op_type_string,
        op_source_account,
        op_source_account_muxed,
        op_account_id,
        op_account_muxed,
        op_account_muxed_id,
        txn_account,
        account_muxed,
        successful,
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
        soroban_function,
        contract_id,
        contract_code_hash,
        soroban_operation_type,
        soroban_address,
        parameters,
        parameters_decoded,
        operation_result_code,
        operation_trace_code,
        details_json,
        current_timestamp() as ingested_at
    from {{ ref("raw_stellar_operations") }}
    {% if max_anchor and is_incremental() %}
    where closed_at >= timestamp_sub(timestamp(date '{{ max_anchor }}'), interval {{ lookback_days }} day)
    {% else %}
    where closed_at >= timestamp_sub(current_timestamp(), interval {{ bootstrap_days }} day)
    {% endif %}
)
select
    operation_id,
    transaction_id,
    transaction_hash,
    ledger_sequence,
    closed_at,
    closed_at_date,
    op_type,
    op_type_string,
    coalesce(op_source_account, txn_account) as source_account,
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
    parameters,
    parameters_decoded,
    op_type in (24, 25, 26) as is_soroban,
    details_json,

    'stellar' as chain,
    'stellar' as vm_type,
    to_hex(md5(concat('stellar', '|', 'stellar'))) as artemis_chain_id,
    'sdf_hubble' as source_system,
    cast(operation_id as string) as source_unique_id,
    to_hex(md5(array_to_string([
        cast(operation_id as string),
        cast(op_type as string),
        transaction_hash,
        cast(successful as string),
        coalesce(to_json_string(details_json), '')
    ], '|'))) as source_row_hash,

    ingested_at,
    current_timestamp() as updated_at
from src
