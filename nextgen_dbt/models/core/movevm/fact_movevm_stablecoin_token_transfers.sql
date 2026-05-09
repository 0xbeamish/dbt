{{ config(
    alias="fact_stablecoin_token_transfers",
    materialized="view",
    database="GOLD",
    schema="MOVEVM",
    snowflake_warehouse='NEXTGEN_MOVEVM_LARGE',
    group="movevm_core"
) }}

{# GOLD.MOVEVM: Stablecoin-scoped MoveVM token transfers (Aptos today; Sui will
   join the family via movevm_chains_config()).

   Filters fact_movevm_token_transfers to contracts classified as stablecoins
   in gold_protocol_contracts (asset_class='stablecoin', is_current=TRUE).

   ADDRESS CASE:
     gold_protocol_contracts lowercases addresses at Bronze. MoveVM addresses
     are 0x-prefixed 64-hex (e.g. 0xa2eda21a... — coin type addresses) — hex
     is canonically lowercase, so lower() is a no-op on canonicalized form.
     We apply lower() at the join boundary defensively to match the dim's
     canonicalization, mirroring the SVM pattern.

   COMPOSITION (single-fact, unlike SVM which unifies token + native):
     MoveVM has no separate native-coin transfer fact yet — APT (the gas/native
     coin) is itself a coin-type with a contract_address in fact_movevm_token_transfers.
     If/when stablecoin scoping needs to coexist with a native-only fact (e.g.
     for Sui's SUI native), revisit this layout. #}

select
    tt.block_timestamp,
    tt.block_date,
    tt.block_number,
    tt.transaction_hash,
    tt.event_index,
    tt.from_address,
    tt.to_address,
    tt.contract_address,
    tt.amount,
    tt.amount_raw,
    tt.transfer_category,
    tt.additional_chain_metadata,
    tt.artemis_chain_id,
    tt.chain,
    tt.vm_type,
    tt.source_system,
    tt.ingested_at,
    tt.updated_at,
    tt.source_row_hash
from {{ ref("fact_movevm_token_transfers") }} tt
inner join {{ ref("gold_protocol_contracts") }} pc
    on lower(tt.contract_address) = pc.contract_address
    and tt.artemis_chain_id = pc.artemis_chain_id
    and pc.asset_class = 'stablecoin'
    and pc.is_current = true
