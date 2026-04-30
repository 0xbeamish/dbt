{{ config(
    alias="fact_native_transfers",
    materialized="view",
    database="GOLD",
    schema="SVM",
    tags=["svm_facts"],
    group="svm_all",
    snowflake_warehouse='SOLANA'
) }}

{# Unified SVM native transfers. UNION ALL generated from svm_chains_config()
   via build_svm_union_all_sql — one leg per chain whose enabled_facts
   includes 'native_transfers'. Single-chain today (Solana); unfiltered (native
   asset is the gas token, no scoping applied). #}

{{ build_svm_union_all_sql('native_transfers') }}
