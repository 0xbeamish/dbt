{{ config(
    alias="fact_token_transfers",
    materialized="view",
    database="GOLD",
    schema="XRPL",
    tags=["xrpl_facts"],
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    group="xrpl_all"
) }}

{# Unified XRPL token transfers. UNION ALL generated from xrpl_chains_config()
   via build_xrpl_union_all_sql — one leg per chain whose enabled_facts
   includes 'token_transfers'. Single-chain today (Ripple).

   Semantics: value-movement rows from PRICED_TRANSFERS, covering both native
   XRP transfers (SYMBOL='XRP', contract_address IS NULL) and IOU transfers
   (SYMBOL=token ticker, contract_address=issuer r... address). Unfiltered
   — stablecoin scoping applied downstream at the labeled view / metrics mart
   layer, parallel to the SVM pattern. #}

{{ build_xrpl_union_all_sql('token_transfers') }}
