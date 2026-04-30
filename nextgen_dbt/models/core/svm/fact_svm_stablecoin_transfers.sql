{{ config(
    alias="stablecoin_transfers",
    materialized="view",
    database="GOLD",
    schema="SVM",
    group="svm_core",
    snowflake_warehouse='SOLANA'
) }}

{# GOLD.SVM: Unified SVM stablecoin-scoped transfers (token + native).

   COMPOSITION: stablecoin SPL transfers (from fact_svm_stablecoin_token_transfers,
   filtered to asset_class='stablecoin' at Bronze) + ALL native SOL transfers
   (from fact_svm_native_transfers, unfiltered).

   Native arm is NOT stablecoin-filtered because native SOL is the gas token —
   there is no stablecoin scoping to apply. Consumers computing stablecoin-only
   flow should filter `transfer_class = 'token'`.

   Token transfers have contract_address and transfer_category; native transfers
   use NULL for both (System Program SOL movement). #}

select
    block_timestamp,
    block_date,
    block_number,
    transaction_hash,
    event_index,
    contract_address,
    from_address,
    to_address,
    amount,
    transfer_category,
    'token' as transfer_class,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at
from {{ ref("fact_svm_stablecoin_token_transfers") }}

union all

select
    block_timestamp,
    block_date,
    block_number,
    transaction_hash,
    event_index,
    null::varchar as contract_address,
    from_address,
    to_address,
    amount,
    null::varchar as transfer_category,
    'native' as transfer_class,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at
from {{ ref("fact_svm_native_transfers") }}
