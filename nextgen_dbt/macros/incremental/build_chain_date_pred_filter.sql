{% macro build_chain_date_pred_filter(lookback_days, fully_backfill_chains=[], only_run_chains=[], date_column='block_date', target_has_chain_column=true) %}
    {#-
        Builds incremental predicate for MERGE operations on EVM fact tables.
        Uses dbt_internal_dest alias required for incremental_predicates config.

        IMPORTANT: This macro uses return() instead of printing output to avoid recursion
        in config blocks. Config evaluation re-renders printed output multiple times, causing
        "maximum recursion depth exceeded" errors.

        SIMPLIFIED: No registry dependency or chain ID mapping. Filters directly on `chain` column.
        Source-side logic (build_evm_union_all_sql) handles new chain detection.

        SYMMETRY WITH CTE-SIDE HELPER:
          - This macro is the predicate-side (DELETE) end of the chain-scope contract.
            CTE-side companion: `build_chain_in_clause(chains, chain_column, table_alias)`
            in the same `macros/incremental/` directory — emits the
            `LOWER(<prefix>chain) IN (...)` fragment used inline by metrics-mart cube CTEs.
            Both honor LOWER(chain) discipline so DELETE scope matches CTE staging scope.
          - Mode-A wrapper: `build_chain_date_range_pred_filter` delegates here when
            start_date/end_date are not provided.

        When lookback_days is none (from get_lookback_days() on --full-refresh),
        returns 1=1 to scan all target data.

        Path A — date_column parameter (Chris ratify msg 902, closes #4080):
        Previously hardcoded `block_date`. Rollup cubes (Phase 1.9) use `week_start_date` /
        `month_start_date` and need their predicate to reference the correct column. Caller
        passes date_column explicitly; default keeps backward compat for daily cubes + the
        core/evm fact models that all use `block_date`.

        Args:
            lookback_days: Number of days to look back (will add +1 for safety buffer), or none for all data
            fully_backfill_chains: List of chain names to force full reprocessing (e.g., ["ethereum"])
            only_run_chains: When non-empty, adds AND chain IN (...) to enable partition pruning
            date_column: Date column name on the target table (default 'block_date'; rollup
                         cubes pass 'week_start_date' / 'month_start_date')
            target_has_chain_column: When True (default), emits chain references in the
                         predicate — the standard path for chain-bearing cube grains.
                         When False, suppresses BOTH the fully_backfill_chains OR clause
                         AND the only_run_chains AND clause to keep the predicate valid
                         on chainless target tables (symbol-grain cubes whose grain is
                         (block_date, contract_address[, transfer_type]) — chain dropped
                         at GROUP BY because contract_address disambiguates cross-chain).
                         Chain scoping for chainless cubes happens at the CTE level via
                         the labeled view; the DELETE predicate doesn't need it because
                         metric_hash incorporates contract_address. Closes the chainless
                         predicate footgun surfaced by the 2026-04-30 ETH first-build.

        Returns:
            SQL predicate string with dbt_internal_dest prefix for use in incremental_predicates
            Or 1=1 when lookback_days is none

        Usage:
            {{ config(
                materialized="incremental",
                incremental_predicates=[
                    build_chain_date_pred_filter(lookback_days, fully_backfill_chains, only_run_chains)
                ]
            ) }}

            -- Rollup cube usage (date_column override):
            {{ config(
                materialized="incremental",
                incremental_predicates=[
                    build_chain_date_pred_filter(
                        lookback_days,
                        fully_backfill_chains=fully_backfill_chains,
                        only_run_chains=only_run_chains,
                        date_column='week_start_date'
                    )
                ]
            ) }}

        Example Output (lookback_days=3, no backfill):
            dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date)

        Example Output (lookback_days=3, backfill chains=["ethereum"]):
            dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date) OR LOWER(dbt_internal_dest.chain) IN ('ethereum')

        Example Output (lookback_days=3, only_run_chains=["ethereum", "kaia"]):
            (dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date)) AND LOWER(dbt_internal_dest.chain) IN ('ethereum', 'kaia')

        Example Output (lookback_days=49, date_column='week_start_date', only_run_chains=['ethereum']):
            (dbt_internal_dest.week_start_date >= dateadd(day, -50, sysdate()::date)) AND LOWER(dbt_internal_dest.chain) IN ('ethereum')

        Example Output (lookback_days=none, i.e. --full-refresh):
            1=1

        Note:
            The dbt_internal_dest prefix is required by dbt's incremental_predicates feature.
            It refers to the target (destination) table during MERGE operations.
            The AND chain IN (...) clause enables Snowflake partition pruning on the clustering key.

        Chainless-target example (target_has_chain_column=false, lookback_days=3,
        only_run_chains=['ethereum'], fully_backfill_chains=['ethereum']):
            (dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date))
        — chain references suppressed because the target table has no chain column.
        Chain scoping is enforced upstream at the CTE-filter level via the labeled view.

        Input validation: date_column must be a plain SQL identifier (alphanumeric +
        underscore, non-digit first char). Same discipline as build_chain_date_range_pred_filter.
    -#}

    {#- Input validation — reject SQL-injection-shaped date_column values. -#}
    {%- if not modules.re.match('^[a-zA-Z_][a-zA-Z0-9_]*$', date_column) -%}
        {%- do exceptions.raise_compiler_error(
            "build_chain_date_pred_filter: date_column must be a valid SQL identifier "
            ~ "(alphanumeric + underscore, non-digit first char). Got: '" ~ date_column ~ "'"
        ) -%}
    {%- endif -%}

    {#- Defensive shape enforcement: fail loud if caller passed a bare string or mapping. -#}
    {%- set fully_backfill_chains = require_string_list(fully_backfill_chains, 'fully_backfill_chains') -%}
    {%- set only_run_chains = require_string_list(only_run_chains, 'only_run_chains') -%}

    {%- if lookback_days is none -%}
        {%- do return("1=1") -%}
    {%- else -%}
        {%- set prefix = "dbt_internal_dest." -%}

        {# Build list of OR clauses (date filter + backfill chains) #}
        {%- set clauses = [] -%}

        {# Always include date-based filter #}
        {%- do clauses.append(prefix ~ date_column ~ " >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate()::date)") -%}

        {# Add backfill chains if specified - filter directly on chain column.
           LOWER(chain) wrap matches build_chain_in_clause CTE-side discipline (Milton polish 2,
           dispatch item 4). Defensive against any source whose chain column isn't already
           lowercased (Bronze normalization is the contract; LOWER() makes drift safe).
           Suppressed when target_has_chain_column=false (chainless cube grains — symbol
           cubes whose target table has no chain column). Without the suppression,
           Snowflake parses the chain reference and raises 904 'invalid identifier
           DBT_INTERNAL_DEST.CHAIN' at MERGE time — the bug surfaced by the
           2026-04-30 ETH first-build. #}
        {%- if target_has_chain_column and fully_backfill_chains|length > 0 -%}
            {%- set chain_names = [] -%}
            {%- for chain in fully_backfill_chains -%}
                {%- do chain_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do clauses.append("LOWER(" ~ prefix ~ "chain) IN (" ~ (chain_names|join(", ")) ~ ")") -%}
        {%- endif -%}

        {# Build the base predicate from OR clauses #}
        {%- set base_pred = clauses|join(" OR ") -%}

        {# Wrap with only_run_chains AND clause for partition pruning. LOWER() symmetric
           with the fully_backfill emit above + with build_chain_in_clause on the CTE side.
           Suppressed when target_has_chain_column=false — same rationale as above. #}
        {%- if target_has_chain_column and only_run_chains|length > 0 -%}
            {%- set only_names = [] -%}
            {%- for chain in only_run_chains -%}
                {%- do only_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do return("(" ~ base_pred ~ ") AND LOWER(" ~ prefix ~ "chain) IN (" ~ (only_names|join(", ")) ~ ")") -%}
        {%- else -%}
            {%- do return("(" ~ base_pred ~ ")") -%}
        {%- endif -%}
    {%- endif -%}
{% endmacro %}
