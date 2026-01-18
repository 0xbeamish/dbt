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
    snowflake_warehouse='NEXTGEN_KAIA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KAIA_SMALL', 'NEXTGEN_KAIA_XL')],
    database="GOLD",
    schema="KAIA"
) }}

-- Gold layer: Production-grade traces (incremental, direct from Bronze)
-- Silver layer deprecated - incremental logic moved here for efficiency
-- Matches Ethereum Silver traces schema exactly


with bronze_traces as (
    -- Reference: dune/bronze/bronze_kaia_traces.sql
    select * from {{ ref("bronze_kaia_traces") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
)

select
    -- Maintain exact column order to match Ethereum Silver traces schema
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
    transaction_hash,  -- Standardized naming (from Bronze)
    transaction_index,  -- Standardized naming (from Bronze)
    trace_index,
    from_address,
    to_address,
    input,
    output,
    type,
    identifier,  -- Mapped from trace_address in Bronze
    sub_traces,
    value,
    value_precise_raw,
    value_precise,
    value_hex,
    gas,
    gas_used,
    tx_from_address,
    tx_to_address,
    origin_function_signature,  -- ⚠️ Always NULL (Dune doesn't provide) - SCHEMA ALIGNMENT ONLY
    trace_succeeded,
    error_reason,
    revert_reason,
    tx_succeeded,
    -- Chain metadata (carried forward from Bronze)
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    -- Carry forward metadata
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from bronze_traces
where {{ build_hash_based_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
