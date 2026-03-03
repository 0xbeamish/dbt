{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_WORLDCHAIN_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_WORLDCHAIN_MEDIUM', 'NEXTGEN_WORLDCHAIN_2XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="WORLDCHAIN",
    group="worldchain"
) }}

-- Gold layer: Production-grade traces (incremental, from Silver)
-- Silver layer active - enriches with tx_from/tx_to addresses via join to transactions
-- Goldsky does NOT provide tx addresses in traces (unlike Dune), so Silver join is required
-- Column schema: gold_columns('evm', 'traces') — see macros/config/gold_schema.sql
--
-- Column notes (Goldsky via Silver):
--   block_date: Carried forward from Bronze for clustering and optimized joins
--   tx_from_address, tx_to_address: Enriched in Silver via join to transactions
--   tx_succeeded: Enriched in Silver via join to transactions
--   origin_function_signature: Always NULL (Goldsky doesn't provide) - SCHEMA ALIGNMENT ONLY


with silver_traces as (
    -- Reference: goldsky/silver/silver_worldchain_traces.sql
    -- Silver joins to transactions to get tx_from_address, tx_to_address, and tx_succeeded
    select * from {{ ref("silver_worldchain_traces") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
)

select
    {{ gold_columns('evm', 'traces') }}
from silver_traces
where {{ build_hash_based_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
