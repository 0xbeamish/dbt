{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="NEARVM",
    tags=["nearvm_facts"],
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="nearvm_all"
) }}

{# Unified NEARVM blocks. UNION ALL generated from nearvm_chains_config() via
   build_nearvm_union_all_sql — one leg per chain whose enabled_facts includes
   'blocks'. Single-chain today (NEAR); Aurora and other near-compatible
   chains onboarded by editing the config. #}

{{ build_nearvm_union_all_sql('blocks') }}
