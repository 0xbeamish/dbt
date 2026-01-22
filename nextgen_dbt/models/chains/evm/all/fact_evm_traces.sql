-- depends_on: {{ ref('gold_chains_metadata') }}

{% set lookback_days = get_lookback_days() %}
{% set force_full_chains = var('force_full_chains', []) %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, force_full_chains)
    ],
    merge_exclude_columns=["transaction_hash", "trace_index", "artemis_chain_id", "ingested_at"],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_MEDIUM', 'NEXTGEN_EVM_2XL')],
    database="GOLD",
    schema="EVM",
    tags=["evm_facts"],
) }}

-- GOLD.EVM: Cross-chain EVM traces
-- CONFIG-DRIVEN: Chains defined in dbt_project.yml vars.evm_chains
--   - To add new chain: Update dbt_project.yml (no SQL edits needed)
--   - Current chains: Ethereum, Kaia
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

with unified_traces as (
    -- CONFIG-DRIVEN UNION ALL: Chains defined in dbt_project.yml vars.evm_chains
    -- To add new chain: Update dbt_project.yml (no SQL edits needed)
    -- Macro handles registry lookup, new chain detection, and forced chain logic
    {{ build_evm_union_all_sql(
        'traces',
        lookback_days=lookback_days,
        force_full_chains=force_full_chains
    ) }}
)

select
    -- Columns from gold tables (schemas aligned across all EVM chains, matching gold_ethereum_traces.sql order)
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze (computed at bronze level for early clustering)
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
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (carried through from Bronze)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash,
    -- Computed columns: Added at unified level
    -- Transfer flags: EVM-agnostic logic for native transfers from traces
    -- Automatically applied to all rows from unified_traces CTE
    -- Use IFF to ensure explicit boolean type and handle NULLs
    -- value_precise_raw is already cast to numeric in Bronze layer
    --
    -- NOTE: This logic is currently EVM-agnostic (works for all EVM chains)
    -- If chain-specific logic is ever needed (e.g., different rules for Polygon vs Ethereum),
    -- consider moving this flag creation to chain-specific layers (e.g., silver_ethereum_traces.sql)
    -- or add conditional logic based on chain column here
    iff(
        tx_succeeded = true
        and trace_succeeded = true
        and type not in ('DELEGATECALL', 'STATICCALL')
        and coalesce(value_precise_raw, 0) > 0,
        true,
        false
    ) as is_native_transfer_from_trace,
    -- Observability: Track how each row was loaded (NEW_CHAIN, INCREMENTAL, FORCED_FULL, FULL_REFRESH)
    _dbt_load_type
from unified_traces
-- HASH-BASED FILTER: Skip rows that already exist with same hash (unchanged data)
-- Uses unique key + hash comparison scoped within lookback window for efficiency
-- Prevents unnecessary MERGE updates when upstream source_row_hash unchanged
where {{ build_hash_based_filter(
    ['transaction_hash', 'trace_index', 'artemis_chain_id'],
    hash_column='source_row_hash',
    lookback_days=lookback_days
) }}

