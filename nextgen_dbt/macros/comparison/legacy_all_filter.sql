{% macro legacy_all_filter(
    source_ref,
    source_alias='ttl',
    lookback_days=none,
    fully_backfill_chains=[],
    only_run_chains=[],
    bridge_table_name='_sc_detected_contracts'
) %}
    {#-
        Emit the legacy `_all` branch filter CTE chain — Phase 1 (COALESCE-to-1 pricing) +
        Phase 2 (NULL/zero amount only). MIRRORS LEGACY VERBATIM per
        `dbt/macros/stablecoins/stablecoin_metrics_all.sql:16`:

            where transfer_volume > 0

        This is the COMPLETE filter set legacy applies for the `_all` branch — no
        self-transfer exclusion, no intra-CEX/MM filter, no NULL passthrough beyond
        the amount-not-positive case.

        Naming convention: the macro outputs a CTE chain ending with
        `stablecoin_transfers_clean` (with trailing comma) so callers (parity cubes
        and `_all`-semantic comparison views) can chain a Phase 3 aggregate CTE
        directly after without prefix. This matches the contract previously
        provided by `apply_legacy_methodology_filters` (deprecated 2026-05-13 per
        Joanna's parity-decomp finding that intra-CEX/MM was the entire driver of
        the legacy-vs-parity drift on the `_all` branch).

        WHY THIS MACRO EXISTS (legacy = parity verbatim principle, Chris tg 1951):
        the legacy `_all` branch reads `fact_<chain>_stablecoin_transfers` with
        `transfer_volume > 0` only — it INCLUDES self-transfer rows, INCLUDES
        intra-CEX/MM rows, INCLUDES rows that nextgen labels as `cex_internal`.
        The previous `apply_legacy_methodology_filters` macro applied the strict
        p2p filter chain UNIVERSALLY, dropping rows that legacy `_all` keeps.
        Empirical impact: USDC ~7.7% mean / USDT ~14.0% mean drift on the `_all`
        branch (Joanna 2026-05-13 decomp).

        Cross-refs:
        - Legacy source-of-truth: `dbt/macros/stablecoins/stablecoin_metrics_all.sql:16`
        - Sibling: `legacy_p2p_filter.sql` — applies the strict p2p filter chain
          (self-transfer + intra-CEX/MM + NULL filters) for callers that want
          legacy `_p2p` branch semantic.
        - Deprecated predecessor: `apply_legacy_methodology_filters.sql` (removed
          this PR). The deprecated macro applied the p2p filter set universally,
          which was the load-bearing parity-drift bug filed as #4515.
        - Plan doc: `~/farm-artemis-data/lumbergh/planning/2026-05-13-parity-drift-alignment-plan.md`
        - Joanna empirical decomp: `~/farm-artemis-data/lumbergh/planning/2026-05-13-parity-filter-decomposition-joanna.md`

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
-- Phase 2 — NULL/zero amount filter (legacy `_all` verbatim)
-- ===========================================================================
-- Mirrors `dbt/macros/stablecoins/stablecoin_metrics_all.sql:16` — the ONLY filter
-- legacy `_all` applies at this layer is `transfer_volume > 0`. No self-transfer
-- exclusion, no intra-CEX/MM filter — those belong to the `_p2p` branch only
-- (see `legacy_p2p_filter.sql`).
stablecoin_transfers_clean as (
    select *
    from stablecoin_transfers_priced
    where amount_usd_legacy is not null
      and amount_usd_legacy > 0
),
{%- endmacro %}
