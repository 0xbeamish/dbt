-- depends_on: {{ ref('gold_chains_metadata') }}

{% set lookback_days = get_lookback_days() %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_chain_date_pred_filter(lookback_days, fully_backfill_chains, only_run_chains)],
    snowflake_warehouse='NEXTGEN_MOVEVM_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_MOVEVM_MEDIUM', 'NEXTGEN_MOVEVM_2XL')],
    post_hook=["{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_movevm_unified", false),
    database="GOLD",
    schema="MOVEVM",
    tags=["movevm_facts"],
    group="movevm_all"
) }}

-- GOLD.MOVEVM: Cross-chain MoveVM blocks (Aptos today; Sui rides the same framework)
-- CONFIG-DRIVEN: Chains defined in movevm_chains_config()
--   - To add new chain: Update movevm_chains_config.sql (no SQL edits needed)
--   - Current chains: Aptos
--
-- INCREMENTAL STRATEGY: delete+insert with partition-level keys (artemis_chain_id, block_date)
-- CLUSTERING: artemis_chain_id, block_date for efficient cross-chain queries

with unified_blocks as (
    {{ build_movevm_union_all_sql(
        'blocks',
        lookback_days=lookback_days,
        fully_backfill_chains=fully_backfill_chains,
        only_run_chains=only_run_chains
    ) }}
)

select
    {{ gold_columns('movevm', 'blocks') }},
    _dbt_load_type
from unified_blocks
