{#
    TODO(#3917): `lookback_days` is a required positional arg but silently
    discarded in Mode C. This is an API smell — callers in Mode C must still
    pass a value that does nothing. When the macro sweep for modular /
    single-purpose decomposition runs per #3917, reconsider the signature:
    - Option: make lookback_days=none default + validate exclusivity with
      start_date/end_date at invocation
    - Option: split into separate lookback-mode and range-mode macros
    - Option: keep as-is if the consolidated build_date_filter(mode=...)
      dispatch absorbs the concern at the signature level
#}
{% macro build_chain_date_range_pred_filter(
    lookback_days,
    fully_backfill_chains=[],
    only_run_chains=[],
    start_date=none,
    end_date=none,
    date_column='block_date',
    target_has_chain_column=true
) %}
    {#-
        Phase 1.0 interim macro — bounded date-range backfill support for metrics-mart v1 cubes.

        Ratified in documentation/plans/2026-04-22-metrics-mart-v1.md §Rollout plan §Phase 1.0.
        Superseded by the 3-mode consolidated build_date_filter dispatch tracked at #3917.

        RELATED MACROS (same chain-scope contract):
          - `build_chain_date_pred_filter` (Mode A baseline; delegated to here when start/end
            dates are not provided).
          - `build_chain_in_clause` (CTE-side companion — emits the
            `LOWER(<prefix>chain) IN (...)` fragment used inline by cube CTEs).
          - `build_stablecoin_contract_date_pred_filter` (bridge variant — wraps this macro
            and OR-extends with the bridge-table contract IN-clause).
        All four honor LOWER(chain) discipline so CTE staging and DELETE predicate scopes
        are symmetric — see `nextgen_dbt/CLAUDE.md` §Chain-Scope Conventions for usage.

        H1 deprecation (2026-04-28): the prior `chains=` parameter (and the `backfill_chains`
        var that fed it) functionally duplicated two existing fleet vars depending on mode —
        in Mode A it was forwarded as `fully_backfill_chains` (OR-clause "force-backfill" semantics),
        in Mode C it was used as the AND-clause partition-pruning predicate (`only_run_chains`
        semantics). Reuse of the existing fleet vars eliminates the gokustats companion PR
        (both already plumbed in NextgenDbtConfig + _NEXTGEN_LIST_VAR_FLAGS) and retires a
        confusingly-named third var.

        Two modes:

        MODE A — lookback passthrough (start_date is none AND end_date is none):
            Delegates to build_chain_date_pred_filter(lookback_days,
                                                     fully_backfill_chains=fully_backfill_chains,
                                                     only_run_chains=only_run_chains).
            Preserves exact safety-buffer + chain-backfill-OR-clause + only_run-AND-wrap semantics
            from the baseline.

        MODE C — bounded absolute range (start_date is not none OR end_date is not none):
            Emits a BETWEEN / >= / <= predicate on date_column.
            `fully_backfill_chains` (when non-empty) appends an OR clause widening the DELETE
            scope to those chains' full history, mirroring Mode A semantics.
            `only_run_chains` (when non-empty) wraps the result with an AND chain IN (...)
            partition-pruning clause, again mirroring Mode A.

        IMPORTANT: like build_chain_date_pred_filter, this macro uses return() instead of
        printing output to avoid recursion inside config() blocks.

        Args:
            lookback_days: int | none — sysdate-relative lookback window for Mode A. Ignored
                           in Mode C (absolute range takes precedence). None → baseline returns
                           1=1 (full-refresh) in Mode A.
            fully_backfill_chains: list[str] — chain names to force full reprocessing via OR
                           clause. Mode A: appended to the date-lookback OR-list. Mode C:
                           appended to the bounded-range OR-list. Names are lowercased.
            only_run_chains: list[str] — chain names to restrict the predicate via AND clause
                           (partition-pruning). Mode A + Mode C: wraps the predicate with
                           `AND chain IN (...)`. Names are lowercased.

                           Path A update (Chris ratify msg 902): only_run_chains now ALSO
                           scopes the source CTEs in metrics-mart cubes via inline
                           `AND LOWER(chain) IN (...)` applied OUTSIDE the bridge OR-group.
                           Predicate-level (DELETE) and CTE-level (staging) chain scope are
                           now symmetric — `dbt run --vars '{"only_run_chains": ["ethereum"]}'`
                           against any cube produces ETH-only rows in the target.

                           Predecessor note (Bolton review #4081, pre-Path A): only_run_chains
                           used to affect the DELETE PREDICATE ONLY; source CTEs read all
                           enabled chains' rows into staging, producing duplicate metric_hash
                           rows on excluded chains under delete+insert. Path A closes this gap
                           — see synthesis §B1 / §D1 + the cube CTE pattern.
                           After Path A: cube CTEs apply `AND LOWER(chain) IN (...)` outside
                           their bridge OR-group, so staging is chain-scoped and DELETE+INSERT
                           round-trip is duplicate-free.
            start_date: str | none — ISO date string 'YYYY-MM-DD' for the lower bound.
            end_date: str | none — ISO date string 'YYYY-MM-DD' for the upper bound.
            date_column: str — defaults 'block_date'. Honored in Mode A and Mode C alike
                               (Path A — closes #4080 macro-internals concern). Rollup cubes
                               (Phase 1.9) pass 'week_start_date' / 'month_start_date' so
                               their predicate references the correct target column. The
                               delegated `build_chain_date_pred_filter` was extended to accept
                               date_column with default 'block_date' for backward compat.
            target_has_chain_column: bool — defaults True. When False, suppresses the
                               fully_backfill_chains OR clause AND the only_run_chains AND
                               clause to keep the predicate valid on chainless cube grains
                               (symbol-grain cubes whose target table has no chain column).
                               Forwarded to build_chain_date_pred_filter in Mode A.
                               Closes the chainless predicate footgun surfaced by the
                               2026-04-30 ETH first-build (Database Error 904 'invalid
                               identifier DBT_INTERNAL_DEST.CHAIN' on the symbol-grain
                               cubes — now `daily_transfer_metrics_symbol[_transfer_type]`
                               post-#5066 rename).

        Reversed-range validation:
            If both start_date and end_date are provided with start_date > end_date (ISO string
            lexicographic comparison), the macro raises a compiler error rather than emitting a
            BETWEEN predicate that would silently match zero rows. Fail-fast at parse time is
            safer than a silent empty backfill.
            (Non-ISO date formats: lexicographic comparison may not reflect chronology. Invocation
            convention per the plan's §Rollout plan is strict ISO 'YYYY-MM-DD'.)

        Returns:
            SQL predicate string with dbt_internal_dest prefix (per incremental_predicates
            convention). Or 1=1 (via Mode A delegation) on full-refresh.

        Mode A examples (delegation — see build_chain_date_pred_filter):
            build_chain_date_range_pred_filter(7, fully_backfill_chains=['ethereum'])
              → (dbt_internal_dest.block_date >= dateadd(day, -8, sysdate()::date)
                 OR LOWER(dbt_internal_dest.chain) IN ('ethereum'))

            build_chain_date_range_pred_filter(7, only_run_chains=['ethereum'])
              → (dbt_internal_dest.block_date >= dateadd(day, -8, sysdate()::date))
                AND LOWER(dbt_internal_dest.chain) IN ('ethereum')

            build_chain_date_range_pred_filter(7,
                fully_backfill_chains=['ethereum'], only_run_chains=['ethereum', 'kaia'])
              → (dbt_internal_dest.block_date >= dateadd(day, -8, sysdate()::date)
                 OR LOWER(dbt_internal_dest.chain) IN ('ethereum'))
                AND LOWER(dbt_internal_dest.chain) IN ('ethereum', 'kaia')

            build_chain_date_range_pred_filter(none)
              → 1=1

        Mode C examples:
            build_chain_date_range_pred_filter(
                7, start_date='2024-01-01', end_date='2024-07-01'
            )
              → dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01'

            build_chain_date_range_pred_filter(
                7, only_run_chains=['ethereum', 'polygon'],
                start_date='2024-01-01', end_date='2024-07-01'
            )
              → (dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01')
                AND LOWER(dbt_internal_dest.chain) IN ('ethereum', 'polygon')

            build_chain_date_range_pred_filter(
                7, fully_backfill_chains=['ethereum'],
                start_date='2024-01-01', end_date='2024-07-01'
            )
              → ((dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01')
                 OR LOWER(dbt_internal_dest.chain) IN ('ethereum'))
              -- Outer parens prevent caller's AND-binding from cutting between our OR
              -- via SQL precedence (Porter review #4081); bridge variant adds its own
              -- outer parens so direct vs bridge callers both behave correctly.

            build_chain_date_range_pred_filter(
                7, fully_backfill_chains=['ethereum'], only_run_chains=['ethereum', 'polygon'],
                start_date='2024-01-01', end_date='2024-07-01'
            )
              → ((dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01')
                 OR LOWER(dbt_internal_dest.chain) IN ('ethereum'))
                AND LOWER(dbt_internal_dest.chain) IN ('ethereum', 'polygon')

            build_chain_date_range_pred_filter(7, start_date='2024-01-01')
              → dbt_internal_dest.block_date >= '2024-01-01'

            build_chain_date_range_pred_filter(7, end_date='2024-07-01')
              → dbt_internal_dest.block_date <= '2024-07-01'

        Usage (in a Phase 1 cube's config block):

            {% set lookback_days = get_lookback_days() %}
            {% set backfill_start = var('backfill_start_date', none) %}
            {% set backfill_end = var('backfill_end_date', none) %}
            {% set fully_backfill_chains = var('fully_backfill_chains', []) %}
            {% set only_run_chains = var('only_run_chains', []) %}

            {{ config(
                materialized='incremental',
                incremental_predicates=[
                    build_chain_date_range_pred_filter(
                        lookback_days,
                        fully_backfill_chains=fully_backfill_chains,
                        only_run_chains=only_run_chains,
                        start_date=backfill_start,
                        end_date=backfill_end
                    )
                ],
                ...
            ) }}

        Runtime invocation for bounded chain-sharded backfill:
            dbt run --select <cube> \
              --vars '{"only_run_chains": ["ethereum"],
                       "backfill_start_date": "2024-01-01",
                       "backfill_end_date": "2024-07-01"}'
    -#}

    {#- Input validation — reject SQL-injection-shaped date_column values. The column name
        is interpolated directly into the emitted predicate string, so it must be a plain
        SQL identifier (leading alpha/underscore, rest alphanumeric/underscore). This guards
        against accidental misuse (e.g., `'block_date OR 1=1--'`) that would compile into a
        malformed predicate. modules.re is dbt's passthrough to Python's re module. -#}
    {%- if not modules.re.match('^[a-zA-Z_][a-zA-Z0-9_]*$', date_column) -%}
        {%- do exceptions.raise_compiler_error(
            "build_chain_date_range_pred_filter: date_column must be a valid SQL identifier "
            ~ "(alphanumeric + underscore, non-digit first char). Got: '" ~ date_column ~ "'"
        ) -%}
    {%- endif -%}

    {#- Defensive shape enforcement: fail loud if caller passed a bare string or mapping. -#}
    {%- set fully_backfill_chains = require_string_list(fully_backfill_chains, 'fully_backfill_chains') -%}
    {%- set only_run_chains = require_string_list(only_run_chains, 'only_run_chains') -%}

    {%- if start_date is none and end_date is none -%}
        {#- Mode A: delegate verbatim to preserve baseline semantics.
            Both fully_backfill_chains (OR-clause force-backfill) and only_run_chains
            (AND-clause partition-pruning wrap) are first-class and forwarded directly.
            date_column threads through to honor rollup-cube columns ('week_start_date' /
            'month_start_date') — closes the Mode A hardcoded-block_date footgun documented
            on issue #4080 and the impl-lens audit §A1. -#}
        {%- set delegated = build_chain_date_pred_filter(
            lookback_days,
            fully_backfill_chains=fully_backfill_chains,
            only_run_chains=only_run_chains,
            date_column=date_column,
            target_has_chain_column=target_has_chain_column
        ) -%}
        {%- do return(delegated) -%}
    {%- else -%}
        {#- Mode C: bounded absolute range. -#}

        {#- Open-ended lower-bound warn: end_date alone is a valid "full-history-up-to-end"
            invocation, but a scan from the beginning of time is almost never what a caller
            intends for bounded backfill. Log at compile/parse time so the intent is visible
            in the dbt run log without blocking. -#}
        {%- if start_date is none and end_date is not none -%}
            {%- do log(
                "build_chain_date_range_pred_filter: end_date provided without start_date — "
                ~ "this produces an open-ended lower-bound scan from the beginning of time. "
                ~ "Pass both bounds for a bounded backfill, or ignore this warning if "
                ~ "full-history-up-to-end-date is intended.",
                info=True
            ) -%}
        {%- endif -%}

        {#- Fail-fast validation: reversed range would silently match zero rows via BETWEEN.
            Lexicographic string comparison is correct for ISO 'YYYY-MM-DD'; non-ISO format is
            out of contract per docstring. -#}
        {%- if start_date is not none and end_date is not none and start_date > end_date -%}
            {%- do exceptions.raise_compiler_error(
                "build_chain_date_range_pred_filter: start_date ('" ~ start_date
                ~ "') is after end_date ('" ~ end_date ~ "'). A BETWEEN predicate with reversed "
                ~ "bounds matches zero rows silently — refusing to emit. Swap the arguments or "
                ~ "drop the one you didn't mean to pass."
            ) -%}
        {%- endif -%}

        {%- set prefix = "dbt_internal_dest." -%}
        {%- set date_expr = prefix ~ date_column -%}

        {%- if start_date is not none and end_date is not none -%}
            {%- set date_clause = date_expr ~ " BETWEEN '" ~ start_date ~ "' AND '" ~ end_date ~ "'" -%}
        {%- elif start_date is not none -%}
            {%- set date_clause = date_expr ~ " >= '" ~ start_date ~ "'" -%}
        {%- else -%}
            {%- set date_clause = date_expr ~ " <= '" ~ end_date ~ "'" -%}
        {%- endif -%}

        {#- Build the inner predicate: date_clause [OR LOWER(chain) IN (fully_backfill_chains)].
            LOWER() symmetric with build_chain_in_clause CTE side and the Mode A delegated baseline
            (Milton polish 2, dispatch item 4).
            Chain OR-clause suppressed when target_has_chain_column=false (chainless cube
            grain — same rationale as Mode A). -#}
        {%- if target_has_chain_column and fully_backfill_chains|length > 0 -%}
            {%- set fb_names = [] -%}
            {%- for chain in fully_backfill_chains -%}
                {%- do fb_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- set inner_pred = "(" ~ date_clause ~ ") OR LOWER(" ~ prefix ~ "chain) IN (" ~ (fb_names|join(", ")) ~ ")" -%}
        {%- else -%}
            {%- set inner_pred = date_clause -%}
        {%- endif -%}

        {#- Wrap with only_run_chains AND clause for partition pruning. LOWER() applied here
            for symmetric chain-emit discipline. When only_run_chains is empty but
            fully_backfill_chains is non-empty, the inner_pred is `(date_clause) OR LOWER(chain) IN (...)`
            — emit it inside outer parens so callers' AND-binding (e.g., MERGE WHEN MATCHED AND <pred>)
            doesn't bind tighter than our OR via SQL precedence (Porter review #4081). The bridge variant
            (build_stablecoin_contract_date_pred_filter) wraps the base in outer parens itself, so the
            6 bridge cubes are unaffected — but the 4 direct callers (fees, by_entity, chain, chain_transfer_type)
            need the parens here.
            Chain AND-clause suppressed when target_has_chain_column=false. -#}
        {%- if target_has_chain_column and only_run_chains|length > 0 -%}
            {%- set only_names = [] -%}
            {%- for chain in only_run_chains -%}
                {%- do only_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do return("(" ~ inner_pred ~ ") AND LOWER(" ~ prefix ~ "chain) IN (" ~ (only_names|join(", ")) ~ ")") -%}
        {%- elif target_has_chain_column and fully_backfill_chains|length > 0 -%}
            {%- do return("(" ~ inner_pred ~ ")") -%}
        {%- else -%}
            {%- do return(inner_pred) -%}
        {%- endif -%}
    {%- endif -%}
{% endmacro %}
