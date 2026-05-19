{#
    BRONZE: reads raw_stellar_contract_events (view → history_contract_events).
    Source partition: closed_at TIMESTAMP MONTH (24 TB total).
    3-day closed_at filter scans ~5.85 GB (verified via dry-run).

    Soroban-only — classic Stellar has no event log.

    Uniqueness: source rows are NOT unique by (transaction_hash, operation_id,
    contract_id) — one operation can emit multiple events from the same
    contract with different topics (verified: 92.4% of 62.97M rows in a
    1-day sample collide on that key). Uniqueness requires event payload.
    `event_id = TO_HEX(SHA256(contract_event_xdr))` — the XDR encoding is
    unique per emitted event by definition — is the natural unique key.

    Topic flattening: topics_decoded[0..3] → topic_0..3 STRING columns. Raw
    topics + data dropped from BRONZE output (no current consumer; saves
    ~half the per-run scan). contract_event_xdr kept in additional_chain_metadata
    for type-aware callers + reconciliation tooling.

    NULL guard: source rows with contract_event_xdr IS NULL are dropped at
    BRONZE — SHA256(NULL) = NULL would yield a NULL event_id, and downstream
    consumers MERGE on unique_key='event_id' where NULL = NULL is false in
    join semantics. Result of NOT guarding: silent duplicate rows accumulating
    every incremental run on the SF iceberg consumer.
#}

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
    to_hex(sha256(contract_event_xdr)) as event_id,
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
    to_hex(sha256(contract_event_xdr)) as source_unique_id,  -- same value as event_id; kept under both names for universal-column compatibility
    to_hex(md5(array_to_string([
        contract_event_xdr,
        cast(event_type_int as string),
        cast(successful as string)
    ], '|'))) as source_row_hash,

    ingested_at,
    current_timestamp() as updated_at
from src
