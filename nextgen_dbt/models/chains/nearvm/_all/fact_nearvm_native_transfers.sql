{{ config(
    alias="fact_native_transfers",
    materialized="view",
    database="GOLD",
    schema="NEARVM",
    tags=["nearvm_facts"],
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="nearvm_all"
) }}

{# Unified NEARVM native transfers. UNION ALL generated from
   nearvm_chains_config() via build_nearvm_union_all_sql — one leg per chain
   whose enabled_facts includes 'native_transfers'. Single-chain today (NEAR);
   unfiltered native NEAR transfers extracted from EZ_ACTIONS
   (ACTION_NAME='Transfer', TRANSFER_ACTION != 'Deposit'). #}

{{ build_nearvm_union_all_sql('native_transfers') }}
