{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="ETHEREUM"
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
    origin_from_address,
    origin_to_address,
    origin_function_signature,
    tx_succeeded,
    topic_data,
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    tx_to_address,  -- Transaction recipient address (for future investigations)
    tx_from_address,  -- Transaction sender address (for USDT Issue/Redeem standardization)
    source_system,
    ingested_at,
    updated_at,
    bronze_source_row_hash,  -- Preserved Bronze hash for data lineage
    source_row_hash
-- Reference: flipside/silver/silver_ethereum_events.sql
from {{ ref("silver_ethereum_events") }}

