-- depends_on: {{ ref('gold_chains_metadata') }}

{% set lookback_days = get_lookback_days() %}
{% set force_full_chains = var('force_full_chains', []) %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["transaction_hash", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, force_full_chains)
    ],
    merge_exclude_columns=["transaction_hash", "artemis_chain_id", "ingested_at"],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_MEDIUM', 'NEXTGEN_EVM_2XL')],
    database="GOLD",
    schema="EVM",
    tags=["evm_facts"],
) }}

-- GOLD.EVM: Cross-chain EVM transactions
-- CONFIG-DRIVEN: Chains defined in dbt_project.yml vars.evm_chains
--   - To add new chain: Update dbt_project.yml (no SQL edits needed)
--   - Current chains: Ethereum (includes genesis transactions), Kaia, Abstract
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

with unified_transactions as (
    -- CONFIG-DRIVEN UNION ALL: Chains defined in dbt_project.yml vars.evm_chains
    -- To add new chain: Update dbt_project.yml (no SQL edits needed)
    -- Macro handles registry lookup, new chain detection, and forced chain logic
    {{ build_evm_union_all_sql(
        'transactions',
        lookback_days=lookback_days,
        force_full_chains=force_full_chains
    ) }}
)

select
    -- Columns from gold tables (schemas aligned across all EVM chains, matching gold_ethereum_transactions.sql order)
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze (computed at bronze level for early clustering)
    transaction_hash,
    from_address,
    to_address,
    origin_function_signature,
    value,
    value_precise_raw,
    value_precise,
    tx_fee,
    tx_fee_precise,
    tx_succeeded,
    tx_type,
    nonce,
    transaction_index,
    input_data,
    gas_price,
    effective_gas_price,
    gas_used,
    gas_limit,
    cumulative_gas_used,
    max_fee_per_gas,
    max_priority_fee_per_gas,
    blob_versioned_hashes,
    max_fee_per_blob_gas,
    blob_gas_used,
    blob_gas_price,
    y_parity,
    access_list,
    authorization_list,
    r,
    s,
    v,
    fallback_price,
    l1_fee,  -- L1 fee for L2 chains (NULL for L1 chains). Used in revenue: fees = (gas_price * gas_used) + l1_fee
    l1_transaction_metadata,  -- L1 transaction metadata JSON for L2 chains (NULL for L1 chains)
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (carried through from Bronze)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash,
    -- Computed columns: Added at unified level
    -- Transfer flags: EVM-agnostic logic for native transfers and gas fees
    -- Automatically applied to all rows from unified_transactions CTE
    --
    -- NOTE: This logic is currently EVM-agnostic (works for all EVM chains)
    -- If chain-specific logic is ever needed (e.g., different rules for Polygon vs Ethereum),
    -- consider moving this flag creation to chain-specific layers (e.g., silver_ethereum_transactions.sql)
    -- or add conditional logic based on chain column here
    (value > 0
        and to_address is not null
        and lower(to_address) not in (lower('0x0000000000000000000000000000000000000000'))
        and lower(from_address) != lower(to_address)) as is_native_transfer_from_tx,
    (gas_used > 0 and gas_price is not null) as is_gas_fee,
    -- Observability: Track how each row was loaded (NEW_CHAIN, INCREMENTAL, FORCED_FULL, FULL_REFRESH)
    _dbt_load_type
from unified_transactions
-- HASH-BASED FILTER: Skip rows that already exist with same hash (unchanged data)
-- Uses unique key + hash comparison scoped within lookback window for efficiency
-- Prevents unnecessary MERGE updates when upstream source_row_hash unchanged
where {{ build_hash_based_filter(
    ['transaction_hash', 'artemis_chain_id'],
    hash_column='source_row_hash',
    lookback_days=lookback_days
) }}

