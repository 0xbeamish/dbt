{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_UNICHAIN_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_UNICHAIN_MEDIUM', 'NEXTGEN_UNICHAIN_2XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="UNICHAIN",
    group="unichain"
) }}

-- Gold layer: Production-grade traces (incremental, from Silver)
-- Silver layer active - enriches with tx_from/tx_to addresses via join to transactions
-- Column schema: gold_columns('evm', 'traces') — see macros/config/gold_schema.sql


with silver_traces as (
    select * from {{ ref("silver_unichain_traces") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    {{ gold_columns('evm', 'traces') }}
from silver_traces
where {{ build_hash_based_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
