{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="SILVER",
    schema="KAIA"
) }}

-- Silver layer: Standardized traces (VM-agnostic schema)
-- Reads from Bronze, carries forward row_hash
-- Matches Ethereum Silver traces schema exactly

{% set lookback_days = var('lookback_days', 3) %}

with bronze_traces as (
    -- Reference: dune/bronze/bronze_kaia_traces.sql
    select * from {{ ref("bronze_kaia_traces") }}
    where {{ date_based_incremental_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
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
    origin_function_signature,
    trace_succeeded,
    error_reason,
    revert_reason,
    tx_succeeded,
    -- Chain metadata (carried forward from Bronze)
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    -- Carry forward metadata
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from bronze_traces
where {{ hash_based_incremental_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash') }}

