-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
{# run_stablecoin_detection macro refs gold_protocol_contracts inside the
   `{% if is_incremental() and needs_model_build() %}` conditional. See
   agg_daily_evm_token_metrics_symbol.sql for full rationale. The chainless
   `target_has_chain_column=false` path on these symbol cubes means the
   predicate macro doesn't emit the dim ref either, so this hint is the
   single source of truth for the gold_protocol_contracts dependency. #}
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = require_chain_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}

{# Rollout gate — default to metrics_enabled_chains(); runtime var wins.
   Lifecycle parity with native_transfers_enabled_chains; remove macro once all chains validate.
   Chain-presence detection (apply_metrics_chain_presence_detection) is INTENTIONALLY OMITTED
   here — the cube target has no `chain` column (chainless by design; chain disambiguated via
   `contract_address`), so SELECT DISTINCT chain FROM {{ this }} would parse-fail. The gate
   alone restricts the source CTE via build_chain_in_clause on the labeled view's `chain`
   column — sufficient to scope output to ETH at the source. #}
{%- set only_run_chains = require_chain_list(var('only_run_chains', []), 'only_run_chains') -%}
{%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# --- Phase 1.4 detection bridge: asset_class reclassification (symbol + transfer-type grain) ---
   Inherits the bridge pattern from agg_daily_evm_token_transfer_metrics (§1.4 / PR #3942).
   Sibling consumer_model='token_metrics_symbol_transfer_type' watermark in
   CORE.REGISTRY.metadata_recency advances independently of other metrics-mart cubes.

   Grain (post-#4267 defensive port): (block_date, contract_address, token_asset_class,
   labeled_transfer_type). Cube is CHAINLESS by design — chain is disambiguated via
   contract_address (each chain's stablecoin deployment lives at a distinct contract for v1
   scope). The port drops token_symbol from GROUP BY (was previously col 3) and uses
   MAX(token_symbol) in SELECT for display, preempting the latent multi-distinct dup pattern
   Joanna's recheck surfaced. Empirically: 4 contracts × 80 rows latent multi-distinct at
   expanded scope (correcting the prior "not observed in current stablecoin universe" claim —
   the latent rows exist but don't currently trigger the unique-key test at ETH-only scope).
   The port preempts dup emergence when the cube rolls out cross-chain. token_symbol remains
   display-only — NOT in metric_hash (Bolton I6). #}
{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='token_metrics_symbol_transfer_type',
      bridge_table_name='_sc_detected_contracts',
      log_header='TOKEN METRICS SYMBOL_TRANSFER_TYPE'
  ) }}
{% endif %}

{{ config(
    alias="daily_token_metrics_symbol_transfer_type",
    enabled=true,
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_stablecoin_contract_date_pred_filter(
            lookback_days,
            '_sc_detected_contracts',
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
            'token_metrics_symbol_transfer_type',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='token_metrics_symbol_transfer_type',
            target_fqn='METRICS.EVM.daily_token_metrics_symbol_transfer_type',
            processed_chains=only_run_chains,
            target_has_chain_column=false
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_metrics_symbol_transfer_type", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 1.3 of metrics-mart v1 per documentation/plans/2026-04-22-metrics-mart-v1.md §1.3.
-- WIDE-CUBE design — paired `_raw` + `_scrubbed` columns for 3 metrics for diagnostic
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
-- `_scrubbed` semantic (transfer_type IS in grain — consumer filters mint/burn at query time):
--   - amount_usd_legacy > 0 (mirrors legacy stablecoin_metrics_all.sql:16; COALESCE-to-1
--     pricing per waterfall_stablecoin_prices.sql:39 `else 1` for stablecoin universe).
--   - NO labeled_transfer_type carve-out — same shape as the SSOT
--     agg_daily_evm_token_transfer_metrics cube; consumers filter mint/burn at query time
--     using the labeled_transfer_type column in the grain.

-- Phase 1 enrichment via legacy_all_filter — symbol+transfer_type grain HAS contract_address
-- in the target schema, so the §1.4 detection bridge IS applied (use_bridge=true). The macro
-- emits the `stablecoin_transfers_enriched` CTE with `amount_usd_legacy = COALESCE(amount_usd, amount_native)`.
{{ legacy_all_filter(
    source_ref=ref('vw_evm_token_transfers_labeled'),
    source_alias='ttl',
    lookback_days=lookback_days,
    fully_backfill_chains=fully_backfill_chains,
    only_run_chains=only_run_chains,
    use_bridge=true,
    bridge_table_name='_sc_detected_contracts'
) }}

daily_metrics as (
    select
        block_date,
        contract_address,
        -- token_symbol dropped from GROUP BY per #4267 defensive port; MAX in SELECT for
        -- display preserves a single value per (date, contract, asset_class, transfer_type)
        -- without conflating the rare multi-distinct case. Bolton I6 — token_symbol is
        -- NOT in metric_hash.
        max(token_symbol) as token_symbol,
        token_asset_class,
        labeled_transfer_type,

        -- _raw flavor: full universe. NULL amount_usd propagates (nextgen-honest pricing-gap).
        sum(amount_usd)                                                                       as transfer_volume_usd_raw,
        sum(amount_native)::float                                                             as transfer_volume_native,
        count(*)                                                                              as transfer_count_raw,
        count(distinct transaction_hash)                                                      as unique_transactions,
        count(distinct from_address)                                                          as unique_senders_raw,
        count(distinct to_address)                                                            as unique_receivers,

        -- _scrubbed flavor: legacy `_all` filter set only — NO mint/burn carve-out at this
        -- grain (transfer_type IS in GROUP BY; consumer filters at query time). Same shape
        -- as the SSOT agg_daily_evm_token_transfer_metrics cube.
        sum(case when amount_usd_legacy > 0
                  then amount_usd_legacy else 0 end)                                          as transfer_volume_usd_scrubbed,
        count(case when amount_usd_legacy > 0
                    then 1 end)                                                               as transfer_count_scrubbed,
        count(distinct case when amount_usd_legacy > 0
                              then from_address end)                                          as unique_senders_scrubbed,

        sum(case when is_supply_increase_mint then amount_usd else 0 end) as mint_volume_usd,
        sum(case when is_supply_increase_mint then amount_native else 0 end)::float as mint_volume_native,
        sum(case when is_supply_decrease_burn then amount_usd else 0 end) as burn_volume_usd,
        sum(case when is_supply_decrease_burn then amount_native else 0 end)::float as burn_volume_native,
        sum(case when is_supply_increase_release then amount_usd else 0 end) as release_volume_usd,
        sum(case when is_supply_increase_release then amount_native else 0 end)::float as release_volume_native,
        sum(case when is_supply_decrease_deposit then amount_usd else 0 end) as deposit_volume_usd,
        sum(case when is_supply_decrease_deposit then amount_native else 0 end)::float as deposit_volume_native
    from stablecoin_transfers_enriched
    group by 1, 2, 4, 5
)

select
    block_date,
    contract_address,
    token_symbol,
    token_asset_class,
    labeled_transfer_type,

    transfer_volume_usd_raw,
    transfer_volume_native,
    transfer_count_raw,
    unique_transactions,
    unique_senders_raw,
    unique_receivers,

    transfer_volume_usd_scrubbed,
    transfer_count_scrubbed,
    unique_senders_scrubbed,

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
        coalesce(token_asset_class, ''),
        coalesce(labeled_transfer_type, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd_raw::varchar, '0'),
        coalesce(transfer_volume_native::varchar, '0'),
        coalesce(transfer_count_raw::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders_raw::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(transfer_volume_usd_scrubbed::varchar, '0'),
        coalesce(transfer_count_scrubbed::varchar, '0'),
        coalesce(unique_senders_scrubbed::varchar, '0'),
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
from daily_metrics
