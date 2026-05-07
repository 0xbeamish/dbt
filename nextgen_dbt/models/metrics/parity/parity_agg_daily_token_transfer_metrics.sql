-- metric_hash_version: v2  (bumped from v1 — value semantics shift due to legacy methodology port)
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}
{% set only_run_chains = var('only_run_chains', []) %}
{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# --- Parity sibling of agg_daily_token_transfer_metrics (C-priced + legacy methodology) ---
   Per the redesign in ~/farm-artemis-data/peter/planning/2026-05-04-parity-cube-c-redesign.md
   (Chris ratify msgs 1840/1842/1844/1846/1848/1850/1859/1861/1863/1865/1867/1869): parity
   cubes read C (canonical pricing, same vw_evm_token_transfers_labeled as production) and
   apply legacy CALCULATION METHODOLOGY (NULL/zero amount filter, COALESCE-to-1 for missing
   stablecoin prices, self-transfer filter, intra-CEX/intra-MM exclusion) inline. Compared
   in tests against legacy fact_<chain>_stablecoin_metrics_* directly. Production cubes
   stay nextgen-correct ("raw flow" semantics; no legacy filters baked in).

   Path C (per ratify §6.8): legacy semantic encoded INLINE in SQL with comments — no
   apply_legacy_X() macros wrapping legacy logic. CTE-per-filter layering (priced → filtered
   → clean → daily_metrics) for readability; each CTE writes the SQL inline.

   Encoded legacy semantics (with source-of-truth references):
   - COALESCE-to-1 for missing stablecoin prices  (mirrors waterfall_stablecoin_prices.sql:39)
   - NULL/zero amount_usd filter                  (mirrors p2p_stablecoin_transfers.sql:18)
   - Self-transfer filter (all branches)          (mirrors p2p_stablecoin_transfers.sql:111)
   - Intra-CEX/intra-MM exclusion (same-app only) (mirrors legacy intra_cex_tx_filter)

   Same alias as #4249's predecessor (parity_daily_token_transfer_metrics) to preserve
   Snowflake table identity. metric_hash_version bumps to v2 because value semantics shift
   (B-priced → C-priced + legacy filters). Detection bridge `_sc_detected_contracts` is
   shared with the production family; watermark `token_transfer_metrics_parity` is independent.
#}

{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='token_transfer_metrics_parity',
      bridge_table_name='_sc_detected_contracts',
      log_header='TOKEN TRANSFER METRICS PARITY (C + legacy methodology)'
  ) }}
{% endif %}

{{ config(
    alias="parity_daily_token_transfer_metrics",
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
            end_date=backfill_end_date
        )
    ],
    cluster_by=["block_date", "artemis_chain_id", "token_asset_class"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'token_transfer_metrics_parity',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='token_transfer_metrics_parity',
            target_fqn='CORE.METRICS.parity_daily_token_transfer_metrics',
            processed_chains=only_run_chains
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_transfer_metrics_parity", false),
    on_schema_change="append_new_columns",
    database="CORE",
    schema="METRICS",
    group="metrics",
    tags=["metrics", "stablecoin", "phase1", "parity", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- ===========================================================================
-- Phase 1 — read labeled view (C-priced) + COALESCE-to-1 for missing prices
-- ===========================================================================
-- Legacy waterfall_stablecoin_prices.sql:39 falls back to `else 1` when the price feed has
-- no entry. For stablecoin contracts (universe filter on token_asset_class below), this
-- means "1 native unit = $1". We materialize amount_usd_legacy = COALESCE(amount_usd,
-- amount_native) — when amount_usd is NULL (missing price), use amount_native (already
-- decimals-corrected at the labeled view layer). Applied universally per ratify §6.3
-- (Chris msg 1844). Note: the 22 hand-curated regional overrides (flex-usd, celo-*, etc.)
-- in the legacy waterfall are NOT replicated here — issue #4198 is the upstream nextgen
-- port. Until #4198 lands, regional stablecoins absorb residual parity drift on the 22
-- specific coingecko_ids.
with stablecoin_transfers_priced as (
    select
        ttl.* exclude (amount_usd),
        coalesce(ttl.amount_usd, ttl.amount_native) as amount_usd_legacy
    from {{ ref("vw_evm_token_transfers_labeled") }} ttl
    where (
        {{ build_date_cte_filter(date_column='ttl.block_date', lookback_days=lookback_days) }}
        {% if is_incremental() and needs_model_build() -%}
        {% set bridge_has_rows = is_bridge_populated('_sc_detected_contracts') %}
        {% if bridge_has_rows %}
        or ttl.contract_address in (select contract_address from _sc_detected_contracts)
        {% endif %}
        {%- endif %}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains, table_alias='ttl') }}
        {%- endif %}
    )
      and ttl.token_asset_class = 'stablecoin'
      {%- if only_run_chains|length > 0 %}
      and {{ build_chain_in_clause(only_run_chains, table_alias='ttl') }}
      {%- endif %}
),

-- ===========================================================================
-- Phase 2a — NULL/zero amount filter + self-transfer filter (universe-wide)
-- ===========================================================================
-- NULL/zero amount filter mirrors legacy `where amount_usd > 0` from
-- p2p_stablecoin_transfers.sql:18 + the upstream stablecoin_transfers macros. Removes
-- rows where the COALESCE-to-1 fallback produced 0 (zero-amount transfers — typically
-- approval events or test transactions).
--
-- Self-transfer filter mirrors legacy `where from_address != to_address` from
-- p2p_stablecoin_transfers.sql:111. Applied universally per ratify §6.4 (#4071 scope
-- expanded from artemis-only to all branches in the parity cube — confirmed by Chris
-- msg 1846).
stablecoin_transfers_filtered as (
    select *
    from stablecoin_transfers_priced
    where amount_usd_legacy is not null
      and amount_usd_legacy > 0
      and from_address != to_address
),

-- ===========================================================================
-- Phase 2b — intra-CEX/intra-MM exclusion (same-app pairs only)
-- ===========================================================================
-- Mirrors legacy's intra_cex_tx_filter semantic. Per ratify §6.2 (Chris msg 1842): mirror
-- legacy's actual filter — same-app market_maker pairs only; preserve cross-MM as
-- legitimate p2p. cex_internal label rows are a SUBSET of this filter (pre-classified
-- same-app cex pair at #4125); the explicit predicate here also catches MM same-app pairs
-- that haven't been re-labeled (Bolton #4268 cascade residual — #4125 fix didn't extend
-- to market_maker). Applied universally so the exclusion semantic is consistent across
-- all parity branches at the cube layer.
stablecoin_transfers_clean as (
    select *
    from stablecoin_transfers_filtered
    where not (
        coalesce(from_sub_category_id, '') in ('cex', 'market_maker')
        and coalesce(to_sub_category_id, '') in ('cex', 'market_maker')
        and from_application_id = to_application_id
        and from_application_id is not null
    )
),

-- ===========================================================================
-- Phase 3 — aggregate at production cube grain (mirrors agg_daily_token_transfer_metrics)
-- ===========================================================================
-- labeled_transfer_type is preserved in grain so the parity test macro can apply
-- branch-specific filters at query time (matches existing test pattern). Sum-additive
-- metrics aggregate across labeled_transfer_type rows; unique_senders/receivers are
-- NOT sum-additive — the parity test macro reads from vw_evm_token_transfers_labeled
-- separately for distinct counts at the legacy chain+contract+date grain.
daily_metrics as (
    select
        block_date,
        artemis_chain_id,
        chain,
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,

        sum(amount_usd_legacy) as transfer_volume_usd,
        sum(amount_native)::float as transfer_volume_native,
        count(*) as transfer_count,
        count(distinct transaction_hash) as unique_transactions,
        count(distinct from_address) as unique_senders,
        count(distinct to_address) as unique_receivers,

        sum(case when is_supply_increase_mint then amount_usd_legacy else 0 end) as mint_volume_usd,
        sum(case when is_supply_increase_mint then amount_native else 0 end)::float as mint_volume_native,
        sum(case when is_supply_decrease_burn then amount_usd_legacy else 0 end) as burn_volume_usd,
        sum(case when is_supply_decrease_burn then amount_native else 0 end)::float as burn_volume_native,
        sum(case when is_supply_increase_release then amount_usd_legacy else 0 end) as release_volume_usd,
        sum(case when is_supply_increase_release then amount_native else 0 end)::float as release_volume_native,
        sum(case when is_supply_decrease_deposit then amount_usd_legacy else 0 end) as deposit_volume_usd,
        sum(case when is_supply_decrease_deposit then amount_native else 0 end)::float as deposit_volume_native
    from stablecoin_transfers_clean
    group by 1, 2, 3, 4, 5, 6, 7
)

select
    block_date,
    artemis_chain_id,
    chain,
    contract_address,
    token_symbol,
    token_asset_class,
    labeled_transfer_type,

    transfer_volume_usd,
    transfer_volume_native,
    transfer_count,
    unique_transactions,
    unique_senders,
    unique_receivers,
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
        coalesce(artemis_chain_id, ''),
        coalesce(lower(contract_address), ''),
        coalesce(token_asset_class, ''),
        coalesce(labeled_transfer_type, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd::varchar, '0'),
        coalesce(transfer_volume_native::varchar, '0'),
        coalesce(transfer_count::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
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
