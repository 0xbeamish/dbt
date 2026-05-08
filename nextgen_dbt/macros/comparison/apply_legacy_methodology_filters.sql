{% macro apply_legacy_methodology_filters(
    source_ref,
    source_alias='ttl',
    lookback_days=none,
    fully_backfill_chains=[],
    only_run_chains=[],
    bridge_table_name='_sc_detected_contracts'
) %}
    {#-
        Emit the 3 legacy-methodology filter CTEs (Phase 1 + Phase 2a + Phase 2b) used by
        parity cubes to mirror legacy fact_<chain>_stablecoin_metrics_<branch> calculation
        semantics on top of the C-priced labeled view.

        Single source-of-truth for the legacy-methodology filter chain. Closes #4358 +
        Lens V1 issue artemis-quality-hub#43 (Q2 verdict — drift-safe path for distinct-
        count comparison views that need to apply the same filters as the parity cube).

        Caller wraps the macro output with the model's preamble + adds Phase 3 aggregate
        + final SELECT. The macro emits, in order:

          - Phase 1 SQL comment header (`-- === ... -- Phase 1 ...`)
          - `with stablecoin_transfers_priced as (...)`,
          - blank line + Phase 2a SQL comment header
          - `stablecoin_transfers_filtered as (...)`,
          - blank line + Phase 2b SQL comment header
          - `stablecoin_transfers_clean as (...)`,
          - blank line

        Trailing `,` after `stablecoin_transfers_clean as (...)` is INCLUDED so the
        caller can chain the next CTE (e.g. `daily_metrics`) directly without prefix.

        Parameters:
            source_ref: dbt ref/source expression — typically `ref('vw_evm_token_transfers_labeled')`.
            source_alias: table alias used in WHERE/SELECT (default 'ttl').
            lookback_days: forwarded to `build_date_cte_filter`.
            fully_backfill_chains: forwarded to `build_chain_in_clause` for the OR-widen path.
            only_run_chains: forwarded to `build_chain_in_clause` for the AND-restrict path.
            bridge_table_name: session temp table populated by run_stablecoin_detection
                (default '_sc_detected_contracts' — matches the EVM cube family).

        Cross-refs:
        - Source-of-truth shape: `nextgen_dbt/models/metrics/parity/parity_agg_daily_token_transfer_metrics.sql`
          pre-extraction (the inlined CTE chain that this macro replaces).
        - Phase 1.5 distinct-count comparison views (Lens V1 PR #38 §3) read from the
          labeled view direct; they should call this macro to get apples-to-apples
          legacy-methodology filtering before count(distinct ...) aggregation. Drift-
          safe vs inlining the same filter logic per-view.
        - Compiled-SQL byte-identity gate: this macro's output must be byte-for-byte
          identical to the pre-extraction inlined shape on `parity_agg_daily_token_transfer_metrics`
          for the extraction PR to land. See PR-A test plan.
    -#}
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
        {{ source_alias }}.* exclude (amount_usd),
        coalesce({{ source_alias }}.amount_usd, {{ source_alias }}.amount_native) as amount_usd_legacy
    from {{ source_ref }} {{ source_alias }}
    where (
        {{ build_date_cte_filter(date_column=source_alias ~ '.block_date', lookback_days=lookback_days) }}
        {% if is_incremental() and needs_model_build() -%}
        {% set bridge_has_rows = is_bridge_populated(bridge_table_name) %}
        {% if bridge_has_rows %}
        or {{ source_alias }}.contract_address in (select contract_address from {{ bridge_table_name }})
        {% endif %}
        {%- endif %}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains, table_alias=source_alias) }}
        {%- endif %}
    )
      and {{ source_alias }}.token_asset_class = 'stablecoin'
      {%- if only_run_chains|length > 0 %}
      and {{ build_chain_in_clause(only_run_chains, table_alias=source_alias) }}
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
{%- endmacro %}
