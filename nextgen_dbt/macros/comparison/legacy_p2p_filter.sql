{% macro legacy_p2p_filter(
    source_ref,
    source_alias='ttl',
    lookback_days=none,
    fully_backfill_chains=[],
    only_run_chains=[],
    bridge_table_name='_sc_detected_contracts'
) %}
    {#-
        Emit the legacy `_p2p` branch filter CTE chain — Phase 1 (COALESCE-to-1
        pricing) + Phase 2a (NULL/zero + self-transfer) + Phase 2b (intra-CEX/MM
        exclusion). MIRRORS LEGACY VERBATIM per `dbt/macros/p2p/p2p_stablecoin_transfers.sql`:

            line 18: where amount_usd > 0
            line 111: where from_address != to_address
            line 87-99 (cex_filter CTE) + line 115: same-app intra-CEX/MM exclusion

        Naming convention: outputs a CTE chain ending with `stablecoin_transfers_clean`
        (with trailing comma) — same contract as the deprecated
        `apply_legacy_methodology_filters` for caller compatibility. Phase 3
        aggregate CTE chains directly after.

        WHY THIS MACRO EXISTS:
        the legacy `_p2p` branch reads `fact_<chain>_p2p_stablecoin_transfers`,
        which is materialized by `p2p_stablecoin_transfers` macro applying the
        full filter chain — self-transfer exclusion + intra-CEX/MM same-app
        exclusion + invalid-address filter (mint/burn via zero-address exclusion)
        + NULL/zero amount filter. Callers wanting parity vs the legacy `_p2p`
        branch should use this macro.

        NOT CALLED FROM PARITY CUBES (post-#4515):
        the parity cubes (parity_agg_daily_evm_token_*) materialize at
        (chain, contract, labeled_transfer_type, date) grain — each row already
        carries a single labeled_transfer_type. The cubes apply `legacy_all_filter`
        (minimal) so that:
        - `_all` view (`labeled_transfer_type NOT IN ('mint', 'burn')`) gets legacy
          `_all` semantic correctly.
        - `_p2p` view (`labeled_transfer_type = 'p2p'`) gets legacy `_p2p` semantic
          to within ~0.05% (self-transfer rows labeled='p2p' aren't excluded by the
          view; legacy strips them via line 111 filter). Acceptable per Joanna's
          empirical decomp finding (self-transfer < 0.05% noise).

        This macro is available for any future strict-`_p2p` consumer that needs
        line-by-line legacy parity (e.g., a parity DAU-p2p view if introduced).
        Cube authors choosing this macro accept that ALL non-p2p rows (mint, burn,
        cex_internal) get filtered out — which is what legacy `_p2p` does.

        Cross-refs:
        - Legacy source-of-truth: `dbt/macros/p2p/p2p_stablecoin_transfers.sql`
          (lines 18, 87-99, 111, 115)
        - Sibling: `legacy_all_filter.sql` — minimal filter for legacy `_all` semantic.
        - Deprecated predecessor: `apply_legacy_methodology_filters.sql` (removed this PR).
          The bug was applying THIS macro's filter set universally to ALL parity-cube
          rows including non-p2p ones — see #4515 + Joanna 2026-05-13 decomp.
        - Plan doc: `~/farm-artemis-data/lumbergh/planning/2026-05-13-parity-drift-alignment-plan.md`

        Parameters:
            source_ref: dbt ref/source expression — typically `ref('vw_evm_token_transfers_labeled')`.
            source_alias: table alias used in WHERE/SELECT (default 'ttl').
            lookback_days: forwarded to `build_date_cte_filter`.
            fully_backfill_chains: forwarded to `build_chain_in_clause` for the OR-widen path.
            only_run_chains: forwarded to `build_chain_in_clause` for the AND-restrict path.
            bridge_table_name: session temp table populated by run_stablecoin_detection
                (default '_sc_detected_contracts' — matches the EVM cube family).
                Pass `none` to disable the bridge check entirely — callers that omit
                run_stablecoin_detection() MUST pass none, or is_bridge_populated() will
                probe a non-existent table, fail-safe to true, and emit an OR-clause
                that Snowflake cannot compile (Object does not exist error).
    -#}
-- ===========================================================================
-- Phase 1 — read labeled view (C-priced) + COALESCE-to-1 for missing prices
-- ===========================================================================
-- Legacy waterfall_stablecoin_prices.sql:39 falls back to `else 1` when the price feed has
-- no entry. For stablecoin contracts (universe filter on token_asset_class below), this
-- means "1 native unit = $1". We materialize amount_usd_legacy = COALESCE(amount_usd,
-- amount_native) — when amount_usd is NULL (missing price), use amount_native (already
-- decimals-corrected at the labeled view layer).
with stablecoin_transfers_priced as (
    select
        {{ source_alias }}.* exclude (amount_usd),
        coalesce({{ source_alias }}.amount_usd, {{ source_alias }}.amount_native) as amount_usd_legacy
    from {{ source_ref }} {{ source_alias }}
    where (
        {{ build_date_cte_filter(date_column=source_alias ~ '.block_date', lookback_days=lookback_days) }}
        {% if is_incremental() and needs_model_build() and bridge_table_name is not none -%}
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
-- Phase 2a — NULL/zero amount filter + self-transfer filter (p2p-only)
-- ===========================================================================
-- NULL/zero amount filter mirrors legacy `where amount_usd > 0` from
-- p2p_stablecoin_transfers.sql:18.
-- Self-transfer filter mirrors legacy `where from_address != to_address` from
-- p2p_stablecoin_transfers.sql:111. Both are p2p-branch semantic.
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
-- Mirrors legacy's intra_cex_tx_filter semantic (p2p_stablecoin_transfers.sql:87-99 +
-- line 115). Same-app cex/market_maker pairs only — preserves cross-MM as legitimate p2p.
-- cex_internal label rows are typically a subset of this filter (pre-classified same-app
-- cex pair); the explicit predicate also catches market_maker same-app pairs.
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
