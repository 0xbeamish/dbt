-- depends_on: {{ ref('gold_chains_metadata') }}

{% set lookback_days = get_lookback_days() %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{{ config(
    alias="fact_transactions",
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

with unified_transactions as (
    -- CONFIG-DRIVEN UNION ALL: Chains defined in dbt_project.yml vars.evm_chains
    -- To add new chain: Update dbt_project.yml (no SQL edits needed)
    -- Macro handles registry lookup, new chain detection, and backfill chain logic
    {{ build_evm_union_all_sql(
        'transactions',
        lookback_days=lookback_days,
        fully_backfill_chains=fully_backfill_chains,
        only_run_chains=only_run_chains
    ) }}
)

select
    {{ gold_columns('evm', 'transactions') }},
    -- Gas-fee flag: semantics are chain-agnostic (every successful tx pays gas).
    -- "Is this tx a native transfer?" is NOT computed here — that's a consumer concern,
    -- because the canonical native-transfer source varies per chain (traces for trace-enabled
    -- chains, tx.value for the rest). fact_evm_native_transfers picks the right source per
    -- chain by reading evm_chains_config().enabled_facts at parse time.
    {# TODO(P2-4): Tron uses Energy/Bandwidth instead of gas — gas_used and gas_price are NULL
       for all Tron transactions, so this expression is always FALSE for Tron. When Tron is
       enabled in the unified layer, update to: COALESCE(gas_used > 0 AND gas_price IS NOT NULL, tx_fee > 0) #}
    (gas_used > 0 and gas_price is not null) as is_gas_fee,
    _dbt_load_type
from unified_transactions

