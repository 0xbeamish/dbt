-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
{# run_stablecoin_detection macro refs gold_protocol_contracts inside the
   `{% if is_incremental() and needs_model_build() %}` conditional, which dbt's
   static analyzer can't trace at run-time compile (parse-time list correctly
   includes the dim — surfaced post-truncate when first incremental build re-
   compiles SQL). This hint makes the dependency explicit. The chainless
   `target_has_chain_column=false` path on these symbol cubes means the predicate
   macro doesn't emit a gold_protocol_contracts ref either, so the hint is the
   single source of truth for the dim dependency. Parity cubes carry the
   dependency via the chain-aware predicate path; they don't need this hint. #}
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

{# --- Phase 1.4 detection bridge: asset_class reclassification (symbol grain) ---
   Inherits the bridge pattern from agg_daily_evm_token_transfer_metrics (§1.4 / PR #3942).
   Sibling consumer_model='token_metrics_symbol' watermark in CORE.REGISTRY.metadata_recency
   advances independently of other metrics-mart cubes.

   Grain (post-#4267 defensive port): (block_date, contract_address, token_asset_class).
   Cube is CHAINLESS by design — chain is disambiguated via contract_address (each chain's
   stablecoin deployment lives at a distinct contract; CREATE2-deterministic same-address-
   multi-chain stablecoin deployments are not in the current stablecoin universe). The port
   drops token_symbol from GROUP BY (was previously col 3) and uses MAX(token_symbol) in
   SELECT for display, preempting the latent multi-distinct dup pattern Joanna's recheck
   surfaced (4 contracts × 80 rows latent at expanded scope; 0 dups in current 30d ETH-only
   scope but will manifest cross-chain). token_symbol remains display-only — NOT in
   metric_hash (Bolton I6). See agg_daily_evm_token_metrics_symbol_transfer_type for the
   companion port at the per-transfer-type grain. #}
{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='token_metrics_symbol',
      bridge_table_name='_sc_detected_contracts',
      log_header='TOKEN METRICS SYMBOL'
  ) }}
{% endif %}

{{ config(
    alias="daily_token_metrics_symbol",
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
            'token_metrics_symbol',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='token_metrics_symbol',
            target_fqn='METRICS.EVM.daily_token_metrics_symbol',
            processed_chains=only_run_chains,
            target_has_chain_column=false
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_metrics_symbol", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 1.3 of metrics-mart v1 per documentation/plans/2026-04-22-metrics-mart-v1.md §1.3.
-- WIDE-CUBE design — paired `_raw` + `_scrubbed` columns for 3 metrics consumed by QH
-- symbol-grain comparison views (transfer_volume_usd, transfer_count, unique_senders).
-- Other measures stay bare at this grain; extend if downstream demand emerges.
--
-- Per-contract daily totals across all transfer types — "USDC daily volume across chains"
-- shape (chain disambiguation via contract_address). Smallest of the §1.3 cubes (~50/day
-- v1 stablecoin scope). token_symbol is display-only — NOT in metric_hash per Bolton I6.
--
-- `_scrubbed` semantic (transfer_type COLLAPSED in GROUP BY, so filter must be cube-baked):
--   - amount_usd_legacy > 0 (mirrors legacy stablecoin_metrics_all.sql:16; COALESCE-to-1
--     pricing per waterfall_stablecoin_prices.sql:39 `else 1` for stablecoin universe).
--   - labeled_transfer_type NOT IN ('mint','burn') — mirrors agg_daily_evm_token_metrics_chain_token.
-- `_scrubbed` DAU = STRICT-A: mint/burn rows excluded entirely from DISTINCT count
-- (legacy treats minters/burners as mechanical flow, not user activity).

-- Phase 1 enrichment via legacy_all_filter — symbol grain HAS contract_address in the
-- target schema, so the §1.4 detection bridge IS applied (use_bridge=true). The macro emits
-- the `stablecoin_transfers_enriched` CTE with `amount_usd_legacy = COALESCE(amount_usd, amount_native)`.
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
        -- display preserves a single value per (date, contract, asset_class) without
        -- conflating the rare multi-distinct case (cross-chain CREATE2 contracts at
        -- expanded scope; latent today). Bolton I6 — token_symbol is NOT in metric_hash.
        max(token_symbol) as token_symbol,
        token_asset_class,

        -- _raw flavor: full universe. NULL amount_usd propagates (nextgen-honest pricing-gap).
        -- Mint/burn rows INCLUDED (transfer_type collapsed in this grain's GROUP BY).
        sum(amount_usd)                                                                       as transfer_volume_usd_raw,
        sum(amount_native)::float                                                             as transfer_volume_native,
        count(*)                                                                              as transfer_count_raw,
        count(distinct transaction_hash)                                                      as unique_transactions,
        count(distinct from_address)                                                          as unique_senders_raw,
        count(distinct to_address)                                                            as unique_receivers,

        -- _scrubbed flavor: legacy `_all` filter set + mint/burn exclusion (symbol-grain
        -- requirement — transfer_type is collapsed in GROUP BY, so consumers cannot filter
        -- mint/burn at query time. Same pattern as agg_daily_evm_token_metrics_chain_token.)
        sum(case when amount_usd_legacy > 0
                  and labeled_transfer_type not in ('mint','burn')
                  then amount_usd_legacy else 0 end)                                          as transfer_volume_usd_scrubbed,
        count(case when amount_usd_legacy > 0
                    and labeled_transfer_type not in ('mint','burn')
                    then 1 end)                                                               as transfer_count_scrubbed,
        count(distinct case when amount_usd_legacy > 0
                              and labeled_transfer_type not in ('mint','burn')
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
    group by 1, 2, 4
)

select
    block_date,
    contract_address,
    token_symbol,
    token_asset_class,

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
        coalesce(token_asset_class, '')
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
