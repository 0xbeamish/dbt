{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key='event_id',
    cluster_by=['block_date'],
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    tags=['stellar', 'nextgen-stellar', 'stellar_facts'],
    group='stellar',
    pre_hook=[
        "{{ refresh_iceberg_table('gold_stellar_contract_events_iceberg') }}",
        "{{ create_iceberg_table('gold_stellar_contract_events_iceberg') }}",
        "{{ refresh_iceberg_table_execute('gold_stellar_contract_events_iceberg') }}"
    ]
) }}

{#
    Nextgen Stellar Soroban contract events (classic Stellar has no event
    log). unique_key=event_id (TO_HEX(SHA256(contract_event_xdr))) — the
    legacy (tx, op, contract) composite was NOT unique (only 7.6% distinct
    on a 63M-row sample per PR #4498 review). Lands at
    GOLD.STELLAR.gold_stellar_contract_events.
#}

select
    event_id,
    block_timestamp,
    block_date,
    block_number,
    transaction_hash,
    transaction_id,
    operation_id,
    contract_id,
    event_type,
    event_type_int,
    successful,
    in_successful_contract_call,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    topics_decoded_json,
    event_data,
    additional_chain_metadata,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    source_unique_id,
    source_row_hash,
    ingested_at,
    updated_at
from {{ source('LEGACY_PROD', 'gold_stellar_contract_events_iceberg') }}
{% if is_incremental() %}
{# Reviewer flag PR #4591 finding #2: embedded `(select max(...) from {{ this }})` is opaque to Snowflake's pruner. Use parse-time
   literal substitution via get_max_block_timestamp(this, 'block_timestamp') so the WHERE clause emits a concrete value the pruner can use. #}
{%- set _max_ts = get_max_block_timestamp(this, 'block_timestamp') -%}
{% if _max_ts is not none %}
where block_timestamp >= dateadd('day', -3, '{{ _max_ts }}'::timestamp_ntz)
{% endif %}
{% endif %}
