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
    snowflake_warehouse='NEXTGEN_COSMOS_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_COSMOS_MEDIUM', 'NEXTGEN_COSMOS_2XL')],
    post_hook=["{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_cosmos_unified", false),
    database="GOLD",
    schema="COSMOS",
    tags=["cosmos_facts"],
    group="cosmos_all"
) }}

-- GOLD.COSMOS: Cross-chain Cosmos transactions
-- CONFIG-DRIVEN: Chains defined in cosmos_chains_config()
--
-- Cosmos transactions are message containers — no from_address/to_address at tx level.
-- Fee model: gas_used/gas_wanted with fixed fee per tx (not per-gas pricing like EVM).

with unified_transactions as (
    {{ build_cosmos_union_all_sql(
        'transactions',
        lookback_days=lookback_days,
        fully_backfill_chains=fully_backfill_chains,
        only_run_chains=only_run_chains
    ) }}
)

select
    {{ gold_columns('cosmos', 'transactions') }},
    _dbt_load_type
from unified_transactions
