-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}

{# Rollout gate — default to metrics_enabled_chains(); runtime var wins. #}
{%- set only_run_chains = var('only_run_chains', []) -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

{# --- Phase 1.4 detection bridge: OMITTED at chain-grain ---
   Same rationale as production agg_daily_evm_token_metrics_chain: target has no
   `contract_address` column (chain-grain aggregates across all stablecoin contracts
   on a chain), so a contract-keyed DELETE predicate would parse-fail. The bridge
   plumbing is therefore omitted entirely — no run_stablecoin_detection() call, no
   contract OR-clause in the source CTE, no bridge-aware pred filter.

   Reclassification semantics at chain-grain mirror production: 7-day lookback
   catches recently-reclassified contracts; older reclassifications require a
   full-refresh (allow_full_refresh_token_metrics_chain_parity=true).

   Watermark via update_metadata_recency is RETAINED for run-health observability —
   consumer_model='token_metrics_chain_parity' is a sibling watermark to the
   production cube's 'token_metrics_chain'. #}

{{ config(
    alias="parity_daily_token_metrics_chain",
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_date_range_pred_filter(
            lookback_days,
            fully_backfill_chains=fully_backfill_chains,
            only_run_chains=only_run_chains,
            start_date=backfill_start_date,
            end_date=backfill_end_date
        )
    ],
    cluster_by=["block_date", "artemis_chain_id"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'token_metrics_chain_parity',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='token_metrics_chain_parity',
            target_fqn='METRICS.EVM.parity_daily_token_metrics_chain',
            processed_chains=only_run_chains,
            target_has_contract_address=false
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_metrics_chain_parity", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="EVM",
    group="metrics_evm_parity",
    tags=["metrics", "stablecoin", "phase1", "parity", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Parity sibling of agg_daily_evm_token_metrics_chain (Phase 1.3 chain-grain cube).
-- Reads `vw_evm_token_transfers_labeled` (C-priced) and applies legacy `_all`
-- calculation methodology inline via the `legacy_all_filter` macro — same pattern
-- as the contract-grain parity siblings (parity_agg_daily_evm_token_transfer_metrics,
-- parity_agg_daily_evm_token_metrics_chain_token). Compared in tests against legacy
-- `fact_<chain>_stablecoin_metrics_all` rolled-up to chain grain.
--
-- Created per Bolton's thinning of agg_comparison_chain_date.sql (Chris tg 3631
-- audit) — the dau_parity arm in the chain-date comparison cube was flagged as
-- a quality_hub principle violation (re-derivation of legacy filters at the
-- comparison layer). This cube moves the re-derivation to the metrics layer; the
-- comparison view becomes a thin SELECT from this cube.
--
-- **Watermark**: own row in CORE.REGISTRY.metadata_recency under
-- `consumer_model='token_metrics_chain_parity'`. Independent of production cube's
-- `token_metrics_chain` watermark. No bridge plumbing at chain grain (see config
-- block comment).
--
-- **Warehouse**: NEXTGEN_EVM_LARGE incremental; NEXTGEN_EVM_4XL on `--full-refresh`
-- (gated by allow_full_refresh_token_metrics_chain_parity).
--
-- **Output shape** mirrors production sibling agg_daily_evm_token_metrics_chain (no
-- contract_address, no token_symbol — chain-grain across all stablecoin contracts).
-- Native-denominated metrics are intentionally OMITTED at this grain (SUM across
-- multiple tokens would mix denominations); see production cube header for the
-- design rationale.

{# Legacy `_all` filter chain — Phase 1 (priced) + Phase 2 (NULL/zero amount only).
   bridge_table_name=none: chain-grain has no bridge plumbing, so we must opt out
   explicitly. Passing the default '_sc_detected_contracts' without calling
   run_stablecoin_detection() would cause is_bridge_populated() to probe a
   non-existent temp table, fail-safe to true, and emit a bridge OR-clause that
   Snowflake cannot compile (Object '_SC_DETECTED_CONTRACTS' does not exist). #}
{{ legacy_all_filter(
    source_ref=ref('vw_evm_token_transfers_labeled'),
    source_alias='ttl',
    lookback_days=lookback_days,
    fully_backfill_chains=fully_backfill_chains,
    only_run_chains=only_run_chains,
    bridge_table_name=none
) }}

-- ===========================================================================
-- Phase 3 — aggregate at chain grain (collapses contract_address + token_symbol)
-- ===========================================================================
daily_metrics as (
    select
        block_date,
        artemis_chain_id,
        chain,
        token_asset_class,

        sum(amount_usd_legacy) as transfer_volume_usd,
        count(*) as transfer_count,
        count(distinct transaction_hash) as unique_transactions,
        count(distinct from_address) as unique_senders,
        count(distinct to_address) as unique_receivers,

        sum(case when is_supply_increase_mint then amount_usd_legacy else 0 end) as mint_volume_usd,
        sum(case when is_supply_decrease_burn then amount_usd_legacy else 0 end) as burn_volume_usd,
        sum(case when is_supply_increase_release then amount_usd_legacy else 0 end) as release_volume_usd,
        sum(case when is_supply_decrease_deposit then amount_usd_legacy else 0 end) as deposit_volume_usd
    from stablecoin_transfers_clean
    group by 1, 2, 3, 4
)

select
    block_date,
    artemis_chain_id,
    chain,
    token_asset_class,

    transfer_volume_usd,
    transfer_count,
    unique_transactions,
    unique_senders,
    unique_receivers,
    mint_volume_usd,
    burn_volume_usd,
    release_volume_usd,
    deposit_volume_usd,

    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(token_asset_class, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd::varchar, '0'),
        coalesce(transfer_count::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(mint_volume_usd::varchar, '0'),
        coalesce(burn_volume_usd::varchar, '0'),
        coalesce(release_volume_usd::varchar, '0'),
        coalesce(deposit_volume_usd::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_metrics
