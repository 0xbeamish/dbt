-- depends_on: {{ ref('gold_chains_metadata') }}

{% set lookback_days = get_lookback_days() %}
{% set force_full_chains = var('force_full_chains', []) %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_number", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, force_full_chains)
    ],
    merge_exclude_columns=["block_number", "artemis_chain_id", "ingested_at"],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_MEDIUM', 'NEXTGEN_EVM_2XL')],
    database="GOLD",
    schema="EVM",
    tags=["evm_facts"],
) }}

-- GOLD.EVM: Cross-chain EVM blocks
-- CONFIG-DRIVEN: Chains defined in dbt_project.yml vars.evm_chains
--   - To add new chain: Update dbt_project.yml (no SQL edits needed)
--   - Current chains: Ethereum, Kaia, Abstract
--   - Future chains: Base, Arbitrum, Optimism, Polygon, etc.
--
-- OPTIMIZATION: block_date computed at Bronze level for early clustering and optimized joins
-- block_date flows through entire pipeline (bronze -> silver -> gold -> unified)
--
-- VM TYPE: Sourced from dim_chains at Bronze layer (chain-defined attribute)
-- Carried through all layers (bronze -> silver -> gold -> unified)
--
-- INCREMENTAL STRATEGY: Registry-based chain-aware incremental loading
--   - Uses persistent registry (int_evm_fact_chain_registry) to track all chains ever seen
--   - New chains (not in registry): Full load (all historical data)
--   - Existing chains (in registry): Hash-based incremental (only changed records in lookback window)
--   - Prevents "time-bomb" bug where inactive chains trigger accidental full loads
--   - Incremental predicates optimize MERGE performance (98%+ scan reduction)
--   - Force chains support: Manual override for specific chain reprocessing
--
-- CLUSTERING: Optimized for cross-chain queries
--   - Clustered by artemis_chain_id, block_date
--   - Enables efficient filtering and GROUP BY operations across chains
--   - Note: vm_type excluded from clustering (always 'evm' in EVM-specific tables)

with unified_blocks as (
    -- CONFIG-DRIVEN UNION ALL: Chains defined in dbt_project.yml vars.evm_chains
    -- To add new chain: Update dbt_project.yml (no SQL edits needed)
    -- Macro handles registry lookup, new chain detection, and forced chain logic
    {{ build_evm_union_all_sql(
        'blocks',
        lookback_days=lookback_days,
        force_full_chains=force_full_chains
    ) }}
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
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (carried through from Bronze)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash,
    -- Observability: Track how each row was loaded (NEW_CHAIN, INCREMENTAL, FORCED_FULL, FULL_REFRESH)
    _dbt_load_type
from unified_blocks
-- HASH-BASED FILTER: Skip rows that already exist with same hash (unchanged data)
-- Uses unique key + hash comparison scoped within lookback window for efficiency
-- Prevents unnecessary MERGE updates when upstream source_row_hash unchanged
where {{ build_hash_based_filter(
    ['block_number', 'artemis_chain_id'],
    hash_column='source_row_hash',
    lookback_days=lookback_days
) }}

