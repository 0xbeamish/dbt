{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="SVM",
    tags=["svm_facts"],
    group="svm_all",
    snowflake_warehouse='SOLANA'
) }}

{# Unified SVM transactions. UNION ALL generated from svm_chains_config()
   via build_svm_union_all_sql — one leg per chain whose enabled_facts
   includes 'transactions'. Single-chain today (Solana); unfiltered. #}

{{ build_svm_union_all_sql('transactions') }}
