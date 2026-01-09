{{ config(
    alias="fact_evm_blocks",
    materialized="incremental",
    unique_key=["block_number", "artemis_chain_id"],
    incremental_strategy="merge",
    merge_exclude_columns=["block_number", "artemis_chain_id", "ingested_at"],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="EVM"
) }}

-- GOLD.UNIFIED: Cross-chain EVM blocks
-- Phase 1: Ethereum, Kaia, Abstract
-- Phase 2+: Add Base, Arbitrum, Optimism, Polygon, etc.
-- Schema contract enforced in Gold layer - using SELECT * for maintainability
-- 
-- OPTIMIZATION: block_date computed at Bronze level for early clustering and optimized joins
-- block_date flows through entire pipeline (bronze -> silver -> gold -> unified)
--
-- VM TYPE: Sourced from dim_chains at Bronze layer (chain-defined attribute)
-- Carried through all layers (bronze -> silver -> gold -> unified)
--
-- INCREMENTAL STRATEGY: Chain-aware hash-based incremental loading
--   - New chains (not in target table): Full load (all historical data, no hash check)
--   - Existing chains (in target table): Hash-based incremental (only changed records in last 3 days)
--   - This allows seamless onboarding of new chains without manual code changes
--   - Each chain's gold table is evaluated independently for incremental logic
--   - Hash-based filtering skips unchanged records, improving efficiency by 60-70%
--
-- CLUSTERING: Optimized for cross-chain queries
--   - Clustered by artemis_chain_id, block_date
--   - Enables efficient filtering and GROUP BY operations across chains
--   - Note: vm_type excluded from clustering (always 'evm' in EVM-specific tables)

{% set lookback_days = var('lookback_days', 3) %}

with existing_chains as (
    -- Identify which chains already exist in the target table (for incremental runs only)
    {% if is_incremental() %}
        select distinct artemis_chain_id
        from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
),

unified_blocks as (
    -- Union all EVM chain gold tables (schemas aligned in Gold layer)
    -- Reference: chains/evm/ethereum/flipside/gold/gold_ethereum_blocks.sql
    select * from {{ ref("gold_ethereum_blocks") }} gb
    where {{ chain_aware_incremental_filter(
        'gb',
        'block_number',
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
    
    UNION ALL
    -- Reference: chains/evm/kaia/dune/gold/gold_kaia_blocks.sql
    select * from {{ ref("gold_kaia_blocks") }} gb_kaia
    where {{ chain_aware_incremental_filter(
        'gb_kaia',
        'block_number',
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
    
    UNION ALL
    -- Reference: chains/evm/abstract/goldsky/gold/gold_abstract_blocks.sql
    select * from {{ ref("gold_abstract_blocks") }} gb_abstract
    where {{ chain_aware_incremental_filter(
        'gb_abstract',
        'block_number',
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
    
    -- Future: Add more chains (each uses the same macro for clean, maintainable code)
    {# UNION ALL
    select * from {{ ref("gold_base_blocks") }} gb_base
        where {{ chain_aware_incremental_filter(
            'gb_base',
            'block_number',
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
    UNION ALL
    select * from {{ ref("gold_arbitrum_blocks") }} gb_arb
        where {{ chain_aware_incremental_filter(
            'gb_arb',
            'block_number',
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
    UNION ALL
    select * from {{ ref("gold_optimism_blocks") }} gb_opt
        where {{ chain_aware_incremental_filter(
            'gb_opt',
            'block_number',
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
    -- etc.
    #}
)

select
    -- Columns from gold tables (schemas aligned across all EVM chains)
    block_number,
    block_hash,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze (computed at bronze level for early clustering)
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
    -- Builder enrichment (Ethereum-specific, NULL for other chains until they add their own enrichment)
    builder_name,
    builder_censors,
    builder_entity,
    builder_category,
    block_burn,
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    vm_type,  -- Chain-defined VM type from dimension table (carried through from Bronze)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash
from unified_blocks

