{#
    Gold view over bronze_stellar_contract_events. Soroban contract events
    only — classic Stellar has no event log. topics_decoded[0..3] flattened
    into topic_0..3 at Bronze; raw topics + data preserved in
    additional_chain_metadata for type-aware callers.
#}

{{ config(
    materialized='view',
    schema='gold_stellar',
    tags=['stellar', 'nextgen-stellar', 'gold'],
    group='stellar'
) }}

select
    event_id,
    closed_at as block_timestamp,
    closed_at_date as block_date,
    ledger_sequence as block_number,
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
from {{ ref('bronze_stellar_contract_events') }}
