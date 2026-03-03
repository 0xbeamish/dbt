{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    full_refresh=var("allow_full_refresh_chains", false),
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ZKSYNC_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ZKSYNC_SMALL', 'NEXTGEN_ZKSYNC_XL')],
    database="GOLD",
    schema="ZKSYNC",
    group="zksync"
) }}

-- Gold layer: Production-grade EVM events (incremental, direct from Bronze)
-- Silver layer deprecated - incremental logic moved here for efficiency
-- Dune provides tx addresses in RAW logs (already in Bronze) - no enrichment needed
-- Column schema: gold_columns('evm', 'events') — see macros/config/gold_schema.sql
-- Notes: origin_function_signature and tx_succeeded always NULL (Dune doesn't provide) - schema alignment only
-- Notes: additional_chain_metadata contains zk_rollup domain (l1_batch_number, l1_batch_tx_index)
-- Reference: dune/bronze/bronze_zksync_events.sql


select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_zksync_events") }}
where {{ build_date_cte_filter(
    date_column='block_date',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
and {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
