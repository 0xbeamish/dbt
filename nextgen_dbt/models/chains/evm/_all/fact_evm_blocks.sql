-- depends_on: {{ ref('gold_chains_metadata') }}

{% set lookback_days = get_lookback_days() %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}
{% set only_run_chains = var('only_run_chains', []) %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_number", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[build_chain_date_pred_filter(lookback_days, fully_backfill_chains, only_run_chains)],
    merge_exclude_columns=["block_number", "artemis_chain_id", "ingested_at"],
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_MEDIUM', 'NEXTGEN_EVM_2XL')],
    post_hook=["{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_evm_unified", false),
    database="GOLD",
    schema="EVM",
    tags=["evm_facts"],
    group="evm_all"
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
--   - Backfill chains support: Manual override for specific chain reprocessing
--
-- CLUSTERING: Optimized for cross-chain queries
--   - Clustered by artemis_chain_id, block_date
--   - Enables efficient filtering and GROUP BY operations across chains
--   - Note: vm_type excluded from clustering (always 'evm' in EVM-specific tables)

with unified_blocks as (
    -- CONFIG-DRIVEN UNION ALL: Chains defined in dbt_project.yml vars.evm_chains
    -- To add new chain: Update dbt_project.yml (no SQL edits needed)
    -- Macro handles registry lookup, new chain detection, and backfill chain logic
    {{ build_evm_union_all_sql(
        'blocks',
        lookback_days=lookback_days,
        fully_backfill_chains=fully_backfill_chains,
        only_run_chains=only_run_chains
    ) }}
)

select
    {{ gold_columns('evm', 'blocks') }},
    -- Observability: Track how each row was loaded (NEW_CHAIN, INCREMENTAL, BACKFILL, FULL_REFRESH)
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

