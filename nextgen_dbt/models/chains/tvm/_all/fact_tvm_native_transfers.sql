{{ config(
    alias="fact_native_transfers",
    materialized="view",
    database="GOLD",
    schema="TVM",
    tags=["tvm_facts"],
    group="tvm_all"
) }}

{# Unified TVM native transfers. UNION ALL generated from tvm_chains_config()
   via build_tvm_union_all_sql — one leg per chain whose enabled_facts
   includes 'native_transfers'. Single-chain today (TON); unfiltered
   (native asset is the gas token, no scoping applied).

   For TON, native_transfers are derived at Bronze from the transactions
   AVRO (fee/forward_ton flows between accounts within a transaction).
   Amount is in TON (divided by 1e9 from source nanoTON). #}

{{ build_tvm_union_all_sql('native_transfers') }}
