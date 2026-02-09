-- depends_on: {{ ref('gold_chains_metadata') }}

{% set lookback_days = get_lookback_days() %}
{% set force_full_chains = var('force_full_chains', []) %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, force_full_chains)
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "artemis_chain_id", "ingested_at"],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_MEDIUM', 'NEXTGEN_EVM_2XL')],
    database="GOLD",
    schema="EVM",
    tags=["evm_facts"]
) }}

-- GOLD.EVM: Cross-chain EVM event logs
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
-- INCREMENTAL STRATEGY: Direct target inspection for chain-aware incremental loading
--   - Queries target table ({{ this }}) directly to detect new vs existing chains
--   - New chains (not in target): Full load (all historical data)
--   - Existing chains (in target): Hash-based incremental (only changed records in lookback window)
--   - Fast: artemis_chain_id is clustered, so chain detection is metadata-only
--   - No registry dependency, no post-hooks needed (simpler architecture)
--   - Incremental predicates optimize MERGE performance (98%+ scan reduction)
--   - Force chains support: Manual override for specific chain reprocessing
--
-- CLUSTERING: Optimized for cross-chain queries
--   - Clustered by artemis_chain_id, block_date
--   - Enables efficient filtering and GROUP BY operations across chains
--   - Note: vm_type excluded from clustering (always 'evm' in EVM-specific tables)

with unified_events as (
    -- CONFIG-DRIVEN UNION ALL: Chains defined in dbt_project.yml vars.evm_chains
    -- To add new chain: Update dbt_project.yml (no SQL edits needed)
    -- Macro handles target table inspection, new chain detection, and forced chain logic
    {{ build_evm_union_all_sql(
        'events',
        lookback_days=lookback_days,
        force_full_chains=force_full_chains
    ) }}
)

select
    -- Columns from gold tables (schemas aligned across all EVM chains, matching gold_ethereum_events.sql order)
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze (computed at bronze level for early clustering)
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
    origin_function_signature,
    tx_succeeded,
    topic_data,
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (carried through from Bronze)
    has_override,  -- Boolean flag: true when override_decoded_log is populated
    override_event_type,  -- Type of override (e.g., 'genesis_transfer', 'tip20_transfer')
    override_decoded_log,  -- Pre-computed decoded log (bypasses UDF when has_override is true)
    tx_to_address,  -- Transaction recipient address (for future investigations)
    tx_from_address,  -- Transaction sender address (for USDT Issue/Redeem standardization)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash,
    -- Observability: Track how each row was loaded (NEW_CHAIN, INCREMENTAL, FORCED_FULL, FULL_REFRESH)
    _dbt_load_type
    -- Note: is_token_transfer flag computed downstream in fact_evm_decoded_events using event_name
    -- This allows for cleaner, more maintainable logic using dimension table event names
from unified_events
-- HASH-BASED FILTER: Skip rows that already exist with same hash (unchanged data)
-- Uses unique key + hash comparison scoped within lookback window for efficiency
-- Prevents unnecessary MERGE updates when upstream source_row_hash unchanged
where {{ build_hash_based_filter(
    ['transaction_hash', 'event_index', 'artemis_chain_id'],
    hash_column='source_row_hash',
    lookback_days=lookback_days
) }}

