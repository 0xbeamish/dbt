{#
    Gold view over bronze_stellar_token_transfers. Unified classic + Soroban
    via is_soroban. contract_address synthesized at Bronze ('native' for XLM,
    asset_code-asset_issuer for classic credit assets, contract_id for Soroban
    SAC). transfer_type derived from event_topic + classic op_type.
#}

{{ config(
    materialized='view',
    schema='gold_stellar',
    tags=['stellar', 'nextgen-stellar', 'gold'],
    group='stellar'
) }}

select
    closed_at as block_timestamp,
    closed_at_date as block_date,
    ledger_sequence as block_number,
    transaction_hash,
    transaction_id,
    operation_id as transfer_index,
    transfer_type,
    from_address,
    to_address,
    to_muxed,
    from_address_type,
    to_address_type,
    contract_address,
    symbol,
    asset_code,
    asset_issuer,
    asset_type,
    contract_id,
    amount,
    source_value,
    event_topic,
    event_type,
    is_soroban,
    unique_key,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    source_unique_id,
    source_row_hash,
    ingested_at,
    updated_at
from {{ ref('bronze_stellar_token_transfers') }}
