{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="TVM",
    tags=["tvm_facts"],
    group="tvm_all"
) }}

{# Unified TVM blocks. UNION ALL generated from tvm_chains_config() via
   build_tvm_union_all_sql — one leg per chain whose enabled_facts includes
   'blocks'. Single-chain today (TON).

   NOTE: TON has no single "block" concept — a TVM block is the tuple
   (workchain, shard, seqno) referenced by mc_block_seqno. This fact table
   exposes block_number = seqno and packs workchain/shard/mc_block_seqno
   as explicit columns for downstream convenience; additional_chain_metadata
   captures further ton-index provenance. #}

{{ build_tvm_union_all_sql('blocks') }}
