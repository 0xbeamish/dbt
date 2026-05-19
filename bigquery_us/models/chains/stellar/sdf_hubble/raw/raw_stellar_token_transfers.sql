{#
    RAW (view): projection of SDF's pre-decoded token_transfers mart.
    Source: hubble-261722.sdf_marts.token_transfers
    Source partition: closed_at TIMESTAMP DAY (8 TB total).
    Unifies classic + Soroban via IS_SOROBAN flag. AMOUNT_RAW preserved as
    STRING (stroops-equivalent raw integer); Bronze casts to NUMERIC(38, 0).
#}

{{ config(materialized='view') }}

select
    unique_key,
    transaction_hash,
    transaction_id,
    operation_id,
    contract_id,
    closed_at,
    date(closed_at) as closed_at_date,
    ledger_sequence,
    `from` as from_address,
    `to` as to_address,
    to_muxed,
    to_muxed_id,
    asset,
    asset_type,
    asset_code,
    asset_issuer,
    amount_raw,
    amount,
    event_topic,
    event_type,
    is_soroban
from {{ source("STELLAR_TOKEN_TRANSFERS", "token_transfers") }}
