{% macro legacy_all_filter(
    source_ref,
    source_alias='ttl',
    lookback_days=none,
    fully_backfill_chains=[],
    only_run_chains=[],
    use_bridge=true,
    bridge_table_name='_sc_detected_contracts'
) %}
    {#-
        Emit the legacy `_all` arm ENRICHMENT CTE chain (Phase 1 only — row-drop
        WHERE has moved into per-caller CASE-WHEN aggregates for the wide-cube
        paired `_all` + `_scrubbed` design).

        SHAPE — single CTE `stablecoin_transfers_enriched`:
            - Reads source labeled view, scoped by date/chain filters + universe
              filter + optional bridge widening.
            - Adds `amount_usd_legacy = COALESCE(amount_usd, amount_native)` — the
              legacy `_all` waterfall fallback. `amount_usd` stays available (NULL
              when pricing missing) for `_all`-flavor consumers.
            - DOES NOT filter on `amount_usd_legacy > 0` — that row-drop is now a
              CASE-WHEN inside the consumer's SUM/COUNT for `_scrubbed` columns.
              Keeps all rows visible so paired `_all` aggregates can sum the full
              universe in the same GROUP BY pass.

        WHY THE SHAPE CHANGED — wide-cube design:
            The wide cube emits paired `_all` + `_scrubbed` columns in a single
            aggregate per row. `_all` sums every row; `_scrubbed` applies legacy
            `_all` filter set via CASE-WHEN. Both columns aggregate from the same
            source rows in the same GROUP BY pass — atomic by `metric_hash`.
            Pushing the WHERE filter into CASE keeps both aggregations visible to
            the cube body without two CTEs.

        Legacy `_all` filter set (mirrored in caller's `_scrubbed` CASE-WHEN, not
        here in the macro):
            - `amount_usd_legacy IS NOT NULL AND amount_usd_legacy > 0` (mirrors
              `stablecoin_metrics_all.sql:16` `WHERE transfer_volume > 0`)
            - At CHAIN-grain (transfer_type collapsed in GROUP BY): also exclude
              `labeled_transfer_type IN ('mint','burn')` — legacy zeros mint/burn
              `transfer_volume` upstream at `agg_chain_stablecoin_transfers.sql:423-425`
              and then drops them via `> 0`. Nextgen labeled view doesn't zero
              mint/burn volume, so the chain-grain `_scrubbed` filter needs the
              explicit transfer_type carve-out. At CONTRACT+transfer_type grain,
              consumers filter mint/burn at query time; no explicit filter needed.

        Parameters:
            source_ref: dbt ref/source expression — typically `ref('vw_evm_token_transfers_labeled')`.
            source_alias: table alias used in WHERE/SELECT (default 'ttl').
            lookback_days: forwarded to `build_date_cte_filter`.
            fully_backfill_chains: forwarded to `build_chain_in_clause` for the OR-widen path.
            only_run_chains: forwarded to `build_chain_in_clause` for the AND-restrict path.
            use_bridge: explicit boolean — when TRUE (default), the macro consults
                `bridge_table_name` for the contract-OR-clause widening (requires the
                caller to have invoked `run_stablecoin_detection()` to populate the bridge).
                When FALSE, the bridge probe is skipped entirely — the macro emits no
                bridge OR-clause regardless of `bridge_table_name`. Use FALSE for
                callers that don't run `run_stablecoin_detection()` (e.g. chain-grain
                cubes without contract_address in their grain — the bridge DELETE
                pred would parse-fail at MERGE time, so the bridge isn't populated
                and probing a missing temp table would fail-safe to TRUE and emit
                an uncompilable OR-clause). Replaces the previous `bridge_table_name=none`
                kludge; explicit boolean is unambiguous and self-documenting.
            bridge_table_name: session temp table name when `use_bridge=true`
                (default '_sc_detected_contracts' — matches the EVM cube family).

        Cross-refs:
            - Legacy source-of-truth: `dbt/macros/stablecoins/stablecoin_metrics_all.sql:16`
            - `agg_chain_stablecoin_transfers.sql:423-425` — upstream mint/burn volume zeroing
            - `flavors/scrubbed.md` — canonical `_scrubbed` semantic
    -#}
{#- Defensive shape enforcement: fail loud if caller passed a bare string or mapping. -#}
{%- set fully_backfill_chains = require_string_list(fully_backfill_chains, 'fully_backfill_chains') -%}
{%- set only_run_chains = require_string_list(only_run_chains, 'only_run_chains') -%}
-- ===========================================================================
-- Phase 1 — read labeled view (C-priced) + COALESCE-to-1 enrichment
-- ===========================================================================
-- Legacy waterfall_stablecoin_prices.sql:39 falls back to `else 1` when the price
-- feed has no entry. For stablecoin contracts (universe filter on token_asset_class
-- below), this means "1 native unit = $1". We carry `amount_usd_legacy = COALESCE(
-- amount_usd, amount_native)` as a NEW column alongside the raw `amount_usd` — so
-- `_all`-flavor consumers can sum raw `amount_usd` and `_scrubbed`-flavor consumers
-- can sum `amount_usd_legacy` (with `> 0` CASE-WHEN gating) in the same aggregate.
with stablecoin_transfers_enriched as (
    select
        {{ source_alias }}.*,
        coalesce({{ source_alias }}.amount_usd, {{ source_alias }}.amount_native) as amount_usd_legacy
    from {{ source_ref }} {{ source_alias }}
    where (
        {{ build_date_cte_filter(date_column=source_alias ~ '.block_date', lookback_days=lookback_days) }}
        {%- if use_bridge %}
        {%- if is_incremental() and needs_model_build() %}
        {%- set bridge_has_rows = is_bridge_populated(bridge_table_name) %}
        {%- if bridge_has_rows %}
        or {{ source_alias }}.contract_address in (select contract_address from {{ bridge_table_name }})
        {%- endif %}
        {%- endif %}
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
{%- endmacro %}
