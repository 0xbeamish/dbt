{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="XRPL",
    tags=["xrpl_facts"],
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    group="xrpl_all"
) }}

{# Unified XRPL transactions. UNION ALL generated from xrpl_chains_config()
   via build_xrpl_union_all_sql — one leg per chain whose enabled_facts
   includes 'transactions'. Single-chain today (Ripple); unfiltered. #}

{{ build_xrpl_union_all_sql('transactions') }}
