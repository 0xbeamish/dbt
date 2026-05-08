{{ config(
    alias="fact_token_transfers",
    materialized="view",
    database="GOLD",
    schema="NEARVM",
    tags=["nearvm_facts"],
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="nearvm_all"
) }}

{# Unified NEARVM token transfers. UNION ALL generated from
   nearvm_chains_config() via build_nearvm_union_all_sql — one leg per chain
   whose enabled_facts includes 'token_transfers'. Single-chain today (NEAR);
   contains NEP-141 FT transfers + native NEAR transfers emitted on NEP-141
   contract-address 'near' (Flipside FACT_TOKEN_TRANSFERS, TRANSFER_TYPE ∈
   {native, nep141}). Additional NEARVM chains onboarded by editing the
   config. #}

{{ build_nearvm_union_all_sql('token_transfers') }}
