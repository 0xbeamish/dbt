{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_CODEX_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_CODEX_SMALL', 'NEXTGEN_CODEX_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="CODEX",
    group="codex"
) }}

-- Gold layer: Production-grade traces (incremental, from Silver)
-- Column schema: gold_columns('evm', 'traces')


with silver_traces as (
    -- Reference: goldsky/silver/silver_codex_traces.sql
    -- Silver joins to transactions to get tx_from_address, tx_to_address, and tx_succeeded
    select * from {{ ref("silver_codex_traces") }}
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
