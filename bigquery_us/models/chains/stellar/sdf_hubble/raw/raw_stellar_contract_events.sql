{#
    RAW (view): projection of crypto-stellar.crypto_stellar.history_contract_events.
    Source partition: closed_at TIMESTAMP MONTH (24 TB total).
    Soroban-only — classic Stellar has no event log. Topics + data are raw
    JSON in the source; passthrough here, Bronze flattens topics_decoded.
#}

{{ config(materialized='view') }}

select
    transaction_hash,
    transaction_id,
    operation_id,
    contract_id,
    closed_at,
    date(closed_at) as closed_at_date,
    ledger_sequence,
    type as event_type_int,
    type_string as event_type,
    successful,
    in_successful_contract_call,
    topics,
    topics_decoded,
    data,
    data_decoded,
    contract_event_xdr,
    batch_id,
    batch_run_date,
    batch_insert_ts
from {{ source("CRYPTO_STELLAR", "history_contract_events") }}
