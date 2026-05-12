{% macro apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) %}
    {#-
        Auto-backfill new chains in metrics-mart cubes. Inspects the target table
        ({{ this }}) for chains that already have rows; any chain in `only_run_chains`
        that is NOT yet present gets appended to `fully_backfill_chains` so its full
        history loads on the next incremental.

        Why this exists:
        When a new chain joins `metrics_enabled_chains()` (e.g., flipping from
        ['ethereum'] to ['ethereum', 'base']), the standard 7-day lookback window
        only covers the last 7 days of that chain's data. Without this macro, the
        cube would have a permanent gap before that 7-day window. By appending the
        new chain to `fully_backfill_chains` at parse time — BEFORE the `config()`
        block renders — the widened `fully_backfill_chains` reaches BOTH the CTE
        filter (via build_chain_in_clause) AND the incremental_predicates DELETE
        (via build_chain_date_range_pred_filter / build_stablecoin_contract_date_pred_filter)
        so Snowflake produces full-history coverage on the first run after rollout.

        Parse-time vs execute-time discipline (see `models/core/evm/CLAUDE.md`
        "Parse-Time vs Execute-Time"): `incremental_predicates` is locked at parse
        time. This macro fires inside the model body BEFORE the `config()` call,
        so the Jinja list mutation reaches the predicate before it's snapshotted.

        Mutation semantics:
        `fully_backfill_chains` is passed by reference (Jinja list); `do append()`
        mutates the caller's list in place. The caller then forwards the (possibly
        widened) list to `build_chain_in_clause`, `build_chain_date_range_pred_filter`,
        `build_stablecoin_contract_date_pred_filter`, etc. — single source of truth.

        Gating:
        - `is_incremental() and execute`: skips during parse (no `{{ this }}` query)
          and during full-refresh / initial create (target table doesn't exist).
        - `only_run_chains | length > 0`: no-op when the rollout gate is empty
          (operator wants all-chains; no chain-presence comparison needed).

        Chainless-target caveat:
        Cubes whose target table has no `chain` column (e.g., the symbol-grain
        cubes that disambiguate via `contract_address`) cannot use this macro.
        The `SELECT DISTINCT chain FROM {{ this }}` query parse-fails on those.
        Apply the gate alone for chainless cubes; chain-presence detection only
        for chain-carrying targets.

        Args:
            only_run_chains: list[str] — current chain scope (from var or
                                          metrics_enabled_chains()).
            fully_backfill_chains: list[str] — mutable list to append new chains to.

        Returns:
            (nothing — mutates fully_backfill_chains in place; logs each append)

        Usage (see any gated cube under models/metrics/parity/ or models/metrics/cubes/
        for the canonical placement — gate block + fully_backfill_chains var + this
        macro call, all before the config() block; full template intentionally not
        inlined here because nested Jinja comments confuse the parser):

            set only_run_chains via the metrics_enabled_chains gate block
            set fully_backfill_chains via var('fully_backfill_chains', [])
            call apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains)
            then config(...)  -- fully_backfill_chains now widened if new chain present

        Cross-refs:
        - Source pattern: `models/core/evm/fact_evm_token_transfers.sql` Phase 1b
          chain-detection block (lines ~80-100) — same mechanic, broader scope
          (the core/evm version also queries a source table; cubes only need to
          compare against `{{ this }}` because their source is the labeled view,
          which is always all-chains).
        - Gate macro: `metrics_enabled_chains()` in `macros/config/evm_chains_config.sql`.
    -#}
    {%- if is_incremental() and execute and only_run_chains | length > 0 -%}
        {%- set existing_chains_query -%}
            SELECT DISTINCT chain FROM {{ this }}
        {%- endset -%}
        {%- set existing_chains_result = run_query(existing_chains_query) -%}
        {%- if existing_chains_result is not none -%}
            {%- set existing_chains_lower = existing_chains_result.columns[0].values() | map('lower') | list -%}
            {%- for chain_name in only_run_chains -%}
                {%- if (chain_name | lower) not in existing_chains_lower -%}
                    {%- do fully_backfill_chains.append(chain_name) -%}
                    {{ log("apply_metrics_chain_presence_detection: '" ~ chain_name ~ "' not in target; appending to fully_backfill_chains for full-history backfill", info=true) }}
                {%- endif -%}
            {%- endfor -%}
        {%- endif -%}
    {%- endif -%}
{% endmacro %}
