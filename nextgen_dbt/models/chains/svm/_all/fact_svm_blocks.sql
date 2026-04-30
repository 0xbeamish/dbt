{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="SVM",
    tags=["svm_facts"],
    group="svm_all",
    snowflake_warehouse='SOLANA'
) }}

{# Unified SVM blocks. UNION ALL generated from svm_chains_config() via
   build_svm_union_all_sql — one leg per chain whose enabled_facts includes
   'blocks'. Single-chain today (Solana). #}

{{ build_svm_union_all_sql('blocks') }}
