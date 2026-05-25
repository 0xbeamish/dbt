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
    snowflake_warehouse='NEXTGEN_COSMOS_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_COSMOS_MEDIUM', 'NEXTGEN_COSMOS_2XL')],
    post_hook=["{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_cosmos_unified", false),
    database="GOLD",
    schema="COSMOS",
    tags=["cosmos_facts"],
    group="cosmos_all"
) }}

-- GOLD.COSMOS: Cross-chain Cosmos blocks
-- CONFIG-DRIVEN: Chains defined in cosmos_chains_config()
--   - To add new chain: Update cosmos_chains_config.sql (no SQL edits needed)
--   - Current chains: Provenance
--
-- INCREMENTAL STRATEGY: delete+insert with partition-level keys (artemis_chain_id, block_date)
--   - Queries target table ({{ this }}) directly to detect new vs existing chains
--   - New chains: Full load (all historical data, DELETE is no-op)
--   - Existing chains: Delete+re-insert affected date partitions in lookback window
--
-- CLUSTERING: artemis_chain_id, block_date for efficient cross-chain queries

with unified_blocks as (
    {{ build_cosmos_union_all_sql(
        'blocks',
        lookback_days=lookback_days,
        fully_backfill_chains=fully_backfill_chains,
        only_run_chains=only_run_chains
    ) }}
)

select
    {{ gold_columns('cosmos', 'blocks') }},
    _dbt_load_type
from unified_blocks
