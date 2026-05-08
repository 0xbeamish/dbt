{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse='NEXTGEN_TON_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TON_XL', 'NEXTGEN_TON_2XL')],
    post_hook=["{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_tvm_transactions", false),
    tags=["tvm_facts", "protect_from_full_refresh"],
    database="GOLD",
    schema="TVM",
    group="tvm_all"
) }}

{# Unified TVM transactions — incremental delete+insert keyed on
   (artemis_chain_id, block_date). Mirrors fact_evm_transactions
   (chains/evm/_all/) materialization. UNION ALL generated from
   tvm_chains_config() via build_tvm_union_all_sql.

   ~3.3B rows historical (TON via ton-index AVRO). View materialization
   re-scans bronze on every consumer query — incremental locks the
   bronze→gold projection so transaction-enriched views, fee analytics,
   and any other consumer hits a stable target.

   Warehouse: NEXTGEN_TON_XL incremental, NEXTGEN_TON_2XL on
   --full-refresh (sized per ton_warehouse_sizing_report.md for the
   3.3B-row baseline).

   Fee columns are in TON (divided by 1e9 from source nanoTON at Bronze). #}

with unioned as (
    {{ build_tvm_union_all_sql('transactions') }}
)

select * from unioned
where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
