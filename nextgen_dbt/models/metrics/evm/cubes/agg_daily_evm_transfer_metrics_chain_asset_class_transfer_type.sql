-- metric_hash_version: v1
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}

{# Rollout gate — default to metrics_enabled_chains(); runtime var wins.
   Lifecycle parity with native_transfers_enabled_chains; remove macro once all chains validate. #}
{%- set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') -%}
{%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

{# --- Phase 1.4 detection bridge: OMITTED at chain-grain ---
   See agg_daily_evm_token_metrics_chain.sql for the full rationale. Same applies here:
   chain-grain target has no contract_address column, so the §1.4 bridge's
   dbt_internal_dest.contract_address DELETE pred would parse-fail. Bridge plumbing
   (execute block + CTE OR + bridge-aware pred filter) omitted entirely.

   The post_hook update_metadata_recency is RETAINED for non-bridge run-health
   observability — operators still need "when did this cube last successfully complete"
   tracking on the registry.

   Native-denominated metrics OMITTED for the same reason as agg_daily_evm_token_metrics_chain:
   chain-level grain sums across multiple tokens with different native denominations. #}

{{ config(
    alias="daily_transfer_metrics_chain_asset_class_transfer_type",
    enabled=true,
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
            'transfer_metrics_chain_asset_class_transfer_type',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='transfer_metrics_chain_asset_class_transfer_type',
            target_fqn='METRICS.EVM.daily_transfer_metrics_chain_asset_class_transfer_type',
            processed_chains=only_run_chains,
            target_has_contract_address=false
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_evm_daily_metrics", false),
    on_schema_change="fail",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 1.3 of metrics-mart v1 per documentation/plans/2026-04-22-metrics-mart-v1.md §1.3.
-- WIDE-CUBE design — paired `_observed` + `_filtered` columns for 3 metrics for diagnostic
-- B↔C parity at the per-(chain, transfer_type) grain (transfer_volume_usd, transfer_count,
-- unique_senders). Other measures stay bare at this grain; extend if downstream demand emerges.
--
-- Chain + transfer-type grain — "Ethereum cex_deposit DAU across all in-scope asset classes"
-- shape. Per-chain per-transfer-type unique_senders is fresh at this grain (no cross-token
-- double-count).
--
-- `_filtered` semantic (transfer_type IS in grain — consumer filters mint/burn at query time):
--   - amount_usd_legacy > 0 (mirrors legacy stablecoin_metrics_all.sql:16; COALESCE-to-1
--     pricing per waterfall_stablecoin_prices.sql:39 `else 1` for stablecoin universe).
--   - NO labeled_transfer_type carve-out — same shape as the symbol_transfer_type cube
--     and SSOT agg_daily_evm_token_transfer_metrics; consumers filter mint/burn at query
--     time using the labeled_transfer_type column in the grain.
--
-- Phase 4 of the 4-PR flavor-pair initiative — extends this chain×transfer_type cube to
-- match Phase 1 (chain×token), Phase 2 (symbol, symbol×transfer_type), Phase 3 (by_entity).
-- See multi-lens synthesis: 2026-05-20-dbt-metrics-evm-multilens-synthesis.md.

-- Phase 1 enrichment via legacy_all_filter — chain-grain target has NO contract_address,
-- so §1.4 detection bridge is OMITTED (use_bridge=false). The macro emits the
-- `stablecoin_transfers_enriched` CTE with `amount_usd_legacy = COALESCE(amount_usd, amount_native)`.
{{ legacy_all_filter(
    source_ref=ref('vw_evm_token_transfers_labeled'),
    source_alias='ttl',
    lookback_days=lookback_days,
    fully_backfill_chains=fully_backfill_chains,
    only_run_chains=only_run_chains,
    use_bridge=false
) }}

daily_metrics as (
    select
        block_date,
        artemis_chain_id,
        chain,
        token_asset_class,
        labeled_transfer_type,

        -- _observed flavor: full universe. NULL amount_usd propagates (nextgen-honest pricing-gap).
        sum(amount_usd)                                                                       as transfer_volume_usd_observed,
        count(*)                                                                              as transfer_count_observed,
        count(distinct transaction_hash)                                                      as unique_transactions,
        count(distinct from_address)                                                          as unique_senders_observed,
        count(distinct to_address)                                                            as unique_receivers,

        -- _filtered flavor: legacy `_all` filter set only — NO mint/burn carve-out at this
        -- grain (transfer_type IS in GROUP BY; consumer filters at query time). Same shape
        -- as agg_daily_evm_token_metrics_symbol_transfer_type and SSOT
        -- agg_daily_evm_token_transfer_metrics.
        sum(case when amount_usd_legacy > 0 then amount_usd_legacy else 0 end)                as transfer_volume_usd_filtered,
        count(case when amount_usd_legacy > 0 then 1 end)                                     as transfer_count_filtered,
        count(distinct case when amount_usd_legacy > 0 then from_address end)                 as unique_senders_filtered,

        sum(case when is_supply_increase_mint then amount_usd else 0 end) as mint_volume_usd,
        sum(case when is_supply_decrease_burn then amount_usd else 0 end) as burn_volume_usd,
        sum(case when is_supply_increase_release then amount_usd else 0 end) as release_volume_usd,
        sum(case when is_supply_decrease_deposit then amount_usd else 0 end) as deposit_volume_usd
    from stablecoin_transfers_enriched
    group by 1, 2, 3, 4, 5
)

select
    block_date,
    artemis_chain_id,
    chain,
    token_asset_class,
    labeled_transfer_type,

    transfer_volume_usd_observed,
    transfer_count_observed,
    unique_transactions,
    unique_senders_observed,
    unique_receivers,

    transfer_volume_usd_filtered,
    transfer_count_filtered,
    unique_senders_filtered,

    mint_volume_usd,
    burn_volume_usd,
    release_volume_usd,
    deposit_volume_usd,

    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(token_asset_class, ''),
        coalesce(labeled_transfer_type, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd_observed::varchar, '0'),
        coalesce(transfer_count_observed::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders_observed::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(transfer_volume_usd_filtered::varchar, '0'),
        coalesce(transfer_count_filtered::varchar, '0'),
        coalesce(unique_senders_filtered::varchar, '0'),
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
