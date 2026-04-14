{{ config(
    alias="transfers",
    materialized="view",
    database="CORE",
    schema="SVM",
    group="svm_core"
) }}

-- CORE.SVM: Unified SVM transfers (token + native)
-- Union of token transfers and native transfers for a single access point.
-- Token transfers have contract_address; native transfers use NULL.
-- Native transfers have no transfer_type; we infer 'transfer' (no mint/burn for SOL here).

select
    block_timestamp,
    block_date,
    block_number,
    tx_hash,
    transfer_index,
    contract_address,
    from_address,
    to_address,
    amount,
    transfer_type,
    'token' as transfer_class,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at
from {{ ref("fact_svm_token_transfers") }}

union all

select
    block_timestamp,
    block_date,
    block_number,
    tx_hash,
    transfer_index,
    contract_address,
    from_address,
    to_address,
    amount,
    null::varchar as transfer_type,
    'native' as transfer_class,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at
from {{ ref("fact_svm_native_transfers") }}
