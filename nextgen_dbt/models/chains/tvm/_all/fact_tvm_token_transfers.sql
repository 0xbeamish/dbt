{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_token_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse='NEXTGEN_TON_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TON_LARGE', 'NEXTGEN_TON_2XL')],
    post_hook=["{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_tvm_token_transfers", false),
    tags=["tvm_facts", "protect_from_full_refresh"],
    database="GOLD",
    schema="TVM",
    group="tvm_all"
) }}

{# Unified TVM token transfers — incremental delete+insert keyed on
   (artemis_chain_id, block_date). UNION ALL generated from
   tvm_chains_config() via build_tvm_union_all_sql — one leg per chain
   whose enabled_facts includes 'token_transfers'. Single-chain today
   (TON); universal (NOT stablecoin-scoped).

   TVM token transfers are pre-decoded jetton transfer/mint/burn events
   (TEP-74 standard) sourced from ton-index RAW_TON_JETTON_EVENTS_AVRO.
   Each row carries transfer_category in {'transfer','mint','burn'} —
   derived directly from the source `type` enum (no decoder pass needed).

   MATERIALIZATION: incremental (was view) — locks in the bronze →
   gold projection so downstream consumers (fact_tvm_address_balances,
   per-VM cubes, vw_tvm_*) aren't repeatedly re-reading the bronze
   incremental. Read-cost parity with fact_evm_token_transfers.

   Note: TON has no generic "events" table in the source; jetton events
   ARE the events. `fact_tvm_events` is intentionally not materialized.

   SUCCESS-FILTER CONTRACT (PR #4761): bronze_ton_token_transfers carries
   `additional_chain_metadata:tx_aborted` through unchanged. The fact layer
   filters out aborted-tx rows here so downstream consumers (address
   balances, per-VM cubes, vw_tvm_*) see "successful transfers" semantics —
   matches EVM convention (`fact_evm_token_transfers` only contains
   successful txns via EVM log emission rule). The `coalesce(..., false)`
   defaults future TVM chains without an aborted concept to "include." #}

with unioned as (
    {{ build_tvm_union_all_sql('token_transfers') }}
)

select * from unioned
where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
  and coalesce(additional_chain_metadata:tx_aborted::boolean, false) = false
