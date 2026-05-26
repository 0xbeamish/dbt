{# event_id = SHA256(tx_id || op_id || xdr); QUALIFY collapses byte-identical same-(tx, op, xdr) source rows. See PR #5020. #}

{% set lookback_days = get_lookback_days() %}
{% set bootstrap_days = var('bootstrap_days', 7) %}
{% set max_anchor = get_max_timestamp(this, 'closed_at_date', partition_filter_lookback_days=90) %}

{# unique_key is documentation-only — dbt-bigquery insert_overwrite replaces
   whole partitions and never consults the key. event_id IS the natural key
   for downstream joins / tests, however. #}
{{ config(
    materialized="incremental",
    incremental_strategy="insert_overwrite",
    partition_by={"field": "closed_at_date", "data_type": "date"},
    cluster_by=["contract_id"],
    unique_key="event_id",
    require_partition_filter=true,
    maximum_bytes_billed=21474836480
) }}

with src as (
    select
        transaction_hash,
        transaction_id,
        operation_id,
        contract_id,
        closed_at,
        date(closed_at) as closed_at_date,
        ledger_sequence,
        event_type_int,
        event_type,
        successful,
        in_successful_contract_call,
        topics_decoded,
        data_decoded,
        contract_event_xdr,
        current_timestamp() as ingested_at
    from {{ ref("raw_stellar_contract_events") }}
    where contract_event_xdr is not null
    {% if max_anchor and is_incremental() %}
      and closed_at >= timestamp_sub(timestamp(date '{{ max_anchor }}'), interval {{ lookback_days }} day)
    {% else %}
      and closed_at >= timestamp_sub(current_timestamp(), interval {{ bootstrap_days }} day)
    {% endif %}
)
select
    to_hex(sha256(concat(
        cast(transaction_id as string),
        '|',
        coalesce(cast(operation_id as string), 'NULL'),
        '|',
        contract_event_xdr
    ))) as event_id,
    transaction_hash,
    transaction_id,
    operation_id,
    contract_id,
    closed_at,
    closed_at_date,
    ledger_sequence,
    event_type,
    event_type_int,
    successful,
    in_successful_contract_call,

    to_json_string(topics_decoded) as topics_decoded_json,
    to_json_string(safe.json_query_array(topics_decoded)[safe_offset(0)]) as topic_0,
    to_json_string(safe.json_query_array(topics_decoded)[safe_offset(1)]) as topic_1,
    to_json_string(safe.json_query_array(topics_decoded)[safe_offset(2)]) as topic_2,
    to_json_string(safe.json_query_array(topics_decoded)[safe_offset(3)]) as topic_3,
    to_json_string(data_decoded) as event_data,

    to_json_string(struct(
        contract_event_xdr
    )) as additional_chain_metadata,

    'stellar' as chain,
    'stellar' as vm_type,
    to_hex(md5(concat('stellar', '|', 'stellar'))) as artemis_chain_id,
    'sdf_hubble' as source_system,
    to_hex(sha256(concat(
        cast(transaction_id as string),
        '|',
        coalesce(cast(operation_id as string), 'NULL'),
        '|',
        contract_event_xdr
    ))) as source_unique_id,  -- same value as event_id; kept under both names for universal-column compatibility
    to_hex(md5(array_to_string([
        contract_event_xdr,
        cast(event_type_int as string),
        cast(successful as string)
    ], '|'))) as source_row_hash,

    ingested_at,
    current_timestamp() as updated_at
from src
qualify row_number() over (
    partition by transaction_id, operation_id, contract_event_xdr
    order by ledger_sequence
) = 1
