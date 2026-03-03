{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    full_refresh=var("allow_full_refresh_chains", false),
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ZKSYNC_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ZKSYNC_MEDIUM', 'NEXTGEN_ZKSYNC_2XL')],
    database="GOLD",
    schema="ZKSYNC",
    group="zksync"
) }}

-- Gold layer: Production-grade traces (incremental, direct from Bronze)
-- Silver layer deprecated - incremental logic moved here for efficiency
-- Matches Ethereum Silver traces schema exactly
-- Column schema: gold_columns('evm', 'traces') — see macros/config/gold_schema.sql
--
-- Column notes (Dune):
--   block_date: Carried forward from Bronze for clustering and optimized joins
--   transaction_hash, transaction_index: Standardized naming (from Bronze)
--   identifier: Mapped from trace_address in Bronze
--   origin_function_signature: Always NULL (Dune doesn't provide) - SCHEMA ALIGNMENT ONLY
--   tx_from_address, tx_to_address: Always NULL (ZkSync traces lack these) - SCHEMA ALIGNMENT ONLY
--   revert_reason: Always NULL (ZkSync traces lack this) - SCHEMA ALIGNMENT ONLY


with bronze_traces as (
    -- Reference: dune/bronze/bronze_zksync_traces.sql
    select * from {{ ref("bronze_zksync_traces") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
)

select
    {{ gold_columns('evm', 'traces') }}
from bronze_traces
where {{ build_hash_based_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
