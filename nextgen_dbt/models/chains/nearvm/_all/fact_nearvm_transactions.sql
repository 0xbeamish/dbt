{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="NEARVM",
    tags=["nearvm_facts"],
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="nearvm_all"
) }}

{# Unified NEARVM transactions. UNION ALL generated from nearvm_chains_config()
   via build_nearvm_union_all_sql — one leg per chain whose enabled_facts
   includes 'transactions'. Single-chain today (NEAR); unfiltered. #}

{{ build_nearvm_union_all_sql('transactions') }}
