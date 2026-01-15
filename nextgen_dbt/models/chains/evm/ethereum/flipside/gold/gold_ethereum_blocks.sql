{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="ETHEREUM"
) }}

-- Gold layer: Production-grade blocks (view over Silver)
-- Builder enrichment included (added in Bronze, flows through all layers)
-- Clustering and incremental logic handled in Silver layer
-- Gold provides clean abstraction layer for unified/OUTPUTS consumption

select
    block_number,
    block_hash,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
    network,
    tx_count,
    size,
    miner,
    mix_hash,
    extra_data,
    parent_hash,
    gas_used,
    gas_limit,
    base_fee_per_gas,
    blob_gas_used,
    excess_blob_gas,
    difficulty,
    sha3_uncles,
    uncle_blocks,
    nonce,
    receipts_root,
    state_root,
    transactions_root,
    logs_bloom,
    parent_beacon_block_root,
    withdrawals,
    withdrawals_root,
    requests_hash,
    -- Builder enrichment (carried forward from Bronze)
    builder_name,
    builder_censors,
    builder_entity,
    builder_category,
    block_burn,
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash
-- Reference: flipside/silver/silver_ethereum_blocks.sql
from {{ ref("silver_ethereum_blocks") }}

