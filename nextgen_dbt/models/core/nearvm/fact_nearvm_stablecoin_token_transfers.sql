{{ config(
    alias="fact_stablecoin_token_transfers",
    materialized="view",
    database="GOLD",
    schema="NEARVM",
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="nearvm_all"
) }}

{# GOLD.NEARVM: Stablecoin-scoped token transfers view (NEP-141 + native).

   Filters fact_nearvm_token_transfers (the unified NEARVM rollup at
   GOLD.NEARVM.FACT_TOKEN_TRANSFERS, which contains BOTH NEP-141 fungible-token
   transfers AND native NEAR transfers — TRANSFER_TYPE ∈ {native, nep141})
   down to stablecoin contracts via gold_protocol_contracts.

   The stablecoin scoping is contract-address based via the protocol_contracts
   join (asset_class='stablecoin', is_current=true). Native NEAR rows
   (contract_address='near') will not match a stablecoin protocol_contracts
   row and fall out naturally — no manual transfer_type filter needed.

   ADDRESS CASE: NEAR uses account-based addressing with a lowercase canonical
   form (per data-hive-mind: NearVM addresses are lowercaseable). The fact
   table preserves whatever case upstream emits; the join lowercases at the
   boundary because gold_protocol_contracts lowercases all addresses at Bronze.

   Pattern mirrors fact_svm_stablecoin_token_transfers — see SVM core schema
   for the canonical template. #}

select
    tt.block_timestamp,
    tt.block_date,
    tt.block_number,
    tt.transaction_hash,
    tt.event_index,
    tt.contract_address,
    tt.from_address,
    tt.to_address,
    tt.amount,
    tt.transfer_category,
    tt.additional_chain_metadata,
    tt.artemis_chain_id,
    tt.chain,
    tt.vm_type,
    tt.source_system,
    tt.ingested_at
from {{ ref("fact_nearvm_token_transfers") }} tt
inner join {{ ref("gold_protocol_contracts") }} pc
    on lower(tt.contract_address) = pc.contract_address
    and tt.artemis_chain_id = pc.artemis_chain_id
    and pc.is_current = true
    and pc.asset_class = 'stablecoin'
