{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="KAIA"
) }}

-- Gold layer: Production-grade EVM events (view over Silver)
-- Final schema consistency, ready for EVM unified layer stacking
-- Clustering and incremental logic handled in Silver layer
-- Gold provides clean abstraction layer for unified/OUTPUTS consumption

select
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
    transaction_hash,
    transaction_index,
    event_index,
    contract_address,
    topics,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    event_removed,
    origin_function_signature,  -- ⚠️ Always NULL (Dune doesn't provide) - SCHEMA ALIGNMENT ONLY
    tx_succeeded,  -- ⚠️ Always NULL (Dune doesn't provide, not used in Core for events) - SCHEMA ALIGNMENT ONLY
    topic_data,
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    tx_from_address,  -- Transaction sender address (for USDT Issue/Redeem standardization)
    tx_to_address,  -- Transaction recipient address (for future investigations)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash
-- Reference: dune/silver/silver_kaia_events.sql
from {{ ref("silver_kaia_events") }}

