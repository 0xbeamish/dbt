{{ config(
    alias="fact_stablecoin_token_transfers",
    materialized="view",
    database="GOLD",
    schema="SVM",
    tags=["svm_facts"],
    group="svm_all",
    snowflake_warehouse='SOLANA'
) }}

{# Unified SVM stablecoin token transfers. UNION ALL generated from
   svm_chains_config() via build_svm_union_all_sql — one leg per chain whose
   enabled_facts includes 'stablecoin_token_transfers'. Single-chain today
   (Solana); additional SVM chains are onboarded by editing the config. #}

{{ build_svm_union_all_sql('stablecoin_token_transfers') }}
