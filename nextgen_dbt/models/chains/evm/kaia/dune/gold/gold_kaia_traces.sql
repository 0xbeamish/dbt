{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="KAIA"
) }}

-- Gold layer: Production-grade traces (view over Silver)
-- Clustering and incremental logic handled in Silver layer
-- Gold provides clean abstraction layer for unified/OUTPUTS consumption

select
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
    transaction_hash,  -- Standardized naming (from Silver)
    transaction_index,  -- Standardized naming (from Silver)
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
    origin_function_signature,  -- ⚠️ Always NULL (Dune doesn't provide) - SCHEMA ALIGNMENT ONLY
    trace_succeeded,
    error_reason,
    revert_reason,
    tx_succeeded,
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash
-- Reference: dune/silver/silver_kaia_traces.sql
from {{ ref("silver_kaia_traces") }}

