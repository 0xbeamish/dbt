-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
{# run_stablecoin_detection macro refs gold_protocol_contracts inside the
   `{% if is_incremental() and needs_model_build() %}` conditional. See
   agg_daily_evm_token_metrics_symbol.sql for full rationale. The chainless
   `target_has_chain_column=false` path on these symbol cubes means the
   predicate macro doesn't emit the dim ref either, so this hint is the
   single source of truth for the gold_protocol_contracts dependency. #}
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}

{# Rollout gate — default to metrics_enabled_chains(); runtime var wins.
   Lifecycle parity with native_transfers_enabled_chains; remove macro once all chains validate.
   Chain-presence detection (apply_metrics_chain_presence_detection) is INTENTIONALLY OMITTED
   here — the cube target has no `chain` column (chainless by design; chain disambiguated via
   `contract_address`), so SELECT DISTINCT chain FROM {{ this }} would parse-fail. The gate
   alone restricts the source CTE via build_chain_in_clause on the labeled view's `chain`
   column — sufficient to scope output to ETH at the source. #}
{%- set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') -%}
{%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# --- Symbol × transfer-type chainless rollup ---
   Derived from the materialized chain × contract × transfer_type cube. The
   target has no chain column, but it keeps contributing_chains metadata so
   chain provenance is not lost when contract rows are collapsed across chains.
   Distinct counts are chain-scoped, inherited by summing the chain-bearing cube. #}

{{ config(
    alias="daily_transfer_metrics_symbol_transfer_type",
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
            end_date=backfill_end_date,
            target_has_chain_column=false
        )
    ],
    cluster_by=["block_date", "contract_address"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'transfer_metrics_symbol_transfer_type',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='transfer_metrics_symbol_transfer_type',
            target_fqn='METRICS.EVM.daily_transfer_metrics_symbol_transfer_type',
            processed_chains=only_run_chains,
            target_has_chain_column=false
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
-- B↔C parity at the per-transfer-type grain (transfer_volume_usd, transfer_count,
-- unique_senders). No QH comparison view at this grain (mirrors the SSOT
-- agg_daily_evm_token_transfer_metrics precedent — consumers reach SSOT-style views via
-- agg_daily_evm_token_metrics_symbol for the symbol-collapsed comparison surface).
-- Other measures stay bare at this grain; extend if downstream demand emerges.
--
-- Per-contract per-transfer-type cube — "USDC p2p DAU per chain" shape (chain disambiguation
-- via contract_address). Useful for cross-chain symbol slicing where the consumer cares
-- about a specific token across all its deployments at a specific transfer type.
-- token_symbol is display-only — NOT in metric_hash per Bolton I6.
--
-- `_filtered` semantic (transfer_type IS in grain — consumer filters mint/burn at query time):
--   - amount_usd_legacy > 0 (mirrors legacy stablecoin_metrics_all.sql:16; COALESCE-to-1
--     pricing per waterfall_stablecoin_prices.sql:39 `else 1` for stablecoin universe).
--   - NO labeled_transfer_type carve-out — same shape as the SSOT
--     agg_daily_evm_token_transfer_metrics cube; consumers filter mint/burn at query time
--     using the labeled_transfer_type column in the grain.

with daily_metrics as (
    select
        block_date,
        contract_address,
        max(token_symbol) as token_symbol,
        labeled_transfer_type,

        sum(transfer_volume_usd_observed) as transfer_volume_usd_observed,
        sum(transfer_volume_native_observed)::float as transfer_volume_native,
        sum(transfer_count_observed) as transfer_count_observed,
        sum(unique_transactions_observed) as unique_transactions,
        sum(unique_senders_observed) as unique_senders_observed,
        sum(unique_receivers_observed) as unique_receivers,

        sum(transfer_volume_usd_filtered) as transfer_volume_usd_filtered,
        sum(transfer_count_filtered) as transfer_count_filtered,
        sum(unique_senders_filtered) as unique_senders_filtered,

        sum(mint_volume_usd_observed) as mint_volume_usd,
        sum(mint_volume_native_observed)::float as mint_volume_native,
        sum(burn_volume_usd_observed) as burn_volume_usd,
        sum(burn_volume_native_observed)::float as burn_volume_native,
        sum(release_volume_usd_observed) as release_volume_usd,
        sum(release_volume_native_observed)::float as release_volume_native,
        sum(deposit_volume_usd_observed) as deposit_volume_usd,
        sum(deposit_volume_native_observed)::float as deposit_volume_native,

        array_agg(distinct chain) within group (order by chain) as contributing_chains
    from {{ ref('agg_daily_evm_transfer_metrics_chain_contract_transfer_type') }}
    where (
        {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
        {%- if backfill_start_date is not none and backfill_end_date is not none %}
        or (block_date >= date '{{ backfill_start_date }}'
            and block_date <= date '{{ backfill_end_date }}')
        {%- endif %}
    )
    {%- if only_run_chains|length > 0 %}
      and {{ build_chain_in_clause(only_run_chains) }}
    {%- endif %}
    group by 1, 2, 4
),

scoped as (
    select
        *,
        array_size(contributing_chains) as contributing_chain_count,
        case
            when array_size(contributing_chains) = 0 then 'no_chains'
            else 'evm_chains:' || array_to_string(contributing_chains, ',')
        end as chain_scope_label,
        md5(array_to_string(contributing_chains, '|')) as chain_scope_hash
    from daily_metrics
)

select
    block_date,
    contract_address,
    token_symbol,
    labeled_transfer_type,
    contributing_chains,
    contributing_chain_count,
    chain_scope_label,
    chain_scope_hash,

    transfer_volume_usd_observed,
    transfer_volume_native,
    transfer_count_observed,
    unique_transactions,
    unique_senders_observed,
    unique_receivers,

    transfer_volume_usd_filtered,
    transfer_count_filtered,
    unique_senders_filtered,

    mint_volume_usd,
    mint_volume_native,
    burn_volume_usd,
    burn_volume_native,
    release_volume_usd,
    release_volume_native,
    deposit_volume_usd,
    deposit_volume_native,

    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(lower(contract_address), ''),
        coalesce(labeled_transfer_type, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd_observed::varchar, '0'),
        coalesce(transfer_volume_native::varchar, '0'),
        coalesce(transfer_count_observed::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders_observed::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(transfer_volume_usd_filtered::varchar, '0'),
        coalesce(transfer_count_filtered::varchar, '0'),
        coalesce(unique_senders_filtered::varchar, '0'),
        coalesce(chain_scope_hash, ''),
        coalesce(mint_volume_usd::varchar, '0'),
        coalesce(mint_volume_native::varchar, '0'),
        coalesce(burn_volume_usd::varchar, '0'),
        coalesce(burn_volume_native::varchar, '0'),
        coalesce(release_volume_usd::varchar, '0'),
        coalesce(release_volume_native::varchar, '0'),
        coalesce(deposit_volume_usd::varchar, '0'),
        coalesce(deposit_volume_native::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from scoped
