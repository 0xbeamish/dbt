{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_UNICHAIN_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_UNICHAIN_SMALL', 'NEXTGEN_UNICHAIN_XL')],
    database="GOLD",
    schema="UNICHAIN"
) }}

-- Gold layer: Production-grade traces (incremental, from Silver)
-- Silver layer active - enriches with tx_from/tx_to addresses via join to transactions


with silver_traces as (
    select * from {{ ref("silver_unichain_traces") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    transaction_index,
    trace_index,
    from_address,
    to_address,
    input,
    output,
    type,
    identifier,
    sub_traces,
    value,
    value_precise_raw,
    value_precise,
    value_hex,
    gas,
    gas_used,
    tx_from_address,
    tx_to_address,
    origin_function_signature,
    trace_succeeded,
    error_reason,
    revert_reason,
    tx_succeeded,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from silver_traces
where {{ build_hash_based_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
