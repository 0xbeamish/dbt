-- depends_on: {{ ref('gold_chains_metadata') }}

{% set lookback_days = get_lookback_days() %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_chain_date_pred_filter(lookback_days, fully_backfill_chains, only_run_chains)],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    post_hook=["{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_evm_unified", false),
    database="GOLD",
    schema="EVM",
    tags=["evm_facts"],
    group="evm_all"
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
-- INCREMENTAL STRATEGY: delete+insert with partition-level keys (artemis_chain_id, block_date)
--   - Queries target table ({{ this }}) directly to detect new vs existing chains
--   - New chains (not in target): Full load (all historical data, DELETE is no-op)
--   - Existing chains (in target): Delete+re-insert affected date partitions in lookback window
--   - DELETE operates on clustering-aligned keys — near-instant partition pruning
--   - INSERT is bulk append with no join — much faster than MERGE row-level matching
--   - Incremental predicates scope DELETE to relevant chains and dates
--   - Backfill chains support: Manual override for specific chain reprocessing
--
-- CLUSTERING: Optimized for cross-chain queries
--   - Clustered by artemis_chain_id, block_date
--   - Enables efficient filtering and GROUP BY operations across chains
--   - Note: vm_type excluded from clustering (always 'evm' in EVM-specific tables)

with unified_traces as (
    -- CONFIG-DRIVEN UNION ALL: Chains defined in dbt_project.yml vars.evm_chains
    -- To add new chain: Update dbt_project.yml (no SQL edits needed)
    -- Macro handles registry lookup, new chain detection, and backfill chain logic
    {{ build_evm_union_all_sql(
        'traces',
        lookback_days=lookback_days,
        fully_backfill_chains=fully_backfill_chains,
        only_run_chains=only_run_chains
    ) }}
)

select
    {{ gold_columns('evm', 'traces') }},
    -- Computed: native transfer flag from traces
    iff(
        tx_succeeded = true
        and trace_succeeded = true
        and type not in ('DELEGATECALL', 'STATICCALL')
        and coalesce(value_precise_raw, 0) > 0,
        true,
        false
    ) as is_native_transfer_from_trace,
    _dbt_load_type
from unified_traces

