{{ config(
    alias="fact_stablecoin_token_transfers",
    materialized="view",
    database="GOLD",
    schema="XRPL",
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    group="xrpl_core"
) }}

{# GOLD.XRPL: Stablecoin-scoped XRPL token transfers (IOU only).

   Filters fact_xrpl_token_transfers (which contains both native XRP and IOU
   value movements, unfiltered) down to issuer-token rows whose
   (artemis_chain_id, contract_address) matches a stablecoin entry in
   gold_protocol_contracts.

   Native XRP rows are excluded naturally because contract_address IS NULL on
   native rows and gold_protocol_contracts has no NULL-address entries. The
   inner join on contract_address performs the filter.

   ADDRESS CASE:
     XRPL issuer addresses are Base58 (case-sensitive — Ripple's r... format).
     gold_protocol_contracts is case-preserving for xrpl (see
     bronze_protocol_contracts.sql line 75-79: `vm_type in ('svm','xrpl','tvm',
     'stellar')` skips the lower() that other VMs get). Both sides of this join
     are therefore in the canonical Base58 form — NO lower() applied. Applying
     lower() here would actually break the join (Base58-lower'd address ≠
     Base58 address in the dim).
#}

select
    tt.block_timestamp,
    tt.block_date,
    tt.block_number,
    tt.transaction_hash,
    tt.transaction_index,
    tt.transfer_index,
    tt.transfer_type,
    tt.from_address,
    tt.to_address,
    tt.contract_address,
    tt.symbol,
    tt.amount,
    tt.source_value,
    tt.amount_usd as source_amount_usd,
    tt.is_native_xrp,
    tt.additional_chain_metadata,
    tt.artemis_chain_id,
    tt.chain,
    tt.vm_type,
    tt.source_system,
    tt.ingested_at
from {{ ref("fact_xrpl_token_transfers") }} tt
inner join {{ ref("gold_protocol_contracts") }} pc
    on tt.contract_address = pc.contract_address
    and tt.artemis_chain_id = pc.artemis_chain_id
    and pc.is_current = true
    and pc.asset_class = 'stablecoin'
