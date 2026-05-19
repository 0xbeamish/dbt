{#
    Gold view over bronze_stellar_balances. Per-(day, address, asset)
    end-of-day balance with SDF's 4-component split summed to canonical
    `balance`; component breakdown preserved in additional_chain_metadata.
    Snapshot-only — see Bronze comment on the dropped previous_balance +
    daily_net_flow_native columns and the LAG ratchet bug. Deltas will be
    rebuilt at Silver / metric layer with full history in scope.
#}

{{ config(
    materialized='view',
    schema='gold_stellar',
    tags=['stellar', 'nextgen-stellar', 'gold'],
    group='stellar'
) }}

select
    closed_at_date as block_date,
    address,
    contract_address,
    symbol,
    asset_code,
    asset_issuer,
    asset_type,
    contract_id,
    balance,
    additional_chain_metadata,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    source_unique_id,
    source_row_hash,
    ingested_at,
    updated_at
from {{ ref('bronze_stellar_balances') }}
