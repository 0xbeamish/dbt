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
    chains=[],
    start_date=none,
    end_date=none,
    date_column='block_date'
) %}
    {#-
        Phase 1.0 interim macro — bounded date-range backfill support for metrics-mart v1 cubes.

        Ratified in documentation/plans/2026-04-22-metrics-mart-v1.md §Rollout plan §Phase 1.0.
        Superseded by the 3-mode consolidated build_date_filter dispatch tracked at #3917.

        Two modes:

        MODE A — lookback passthrough (start_date is none AND end_date is none):
            Delegates to build_chain_date_pred_filter(lookback_days, fully_backfill_chains=chains).
            Preserves exact safety-buffer + chain-backfill-OR-clause semantics from the baseline.

        MODE C — bounded absolute range (start_date is not none OR end_date is not none):
            Emits a BETWEEN / >= / <= predicate on date_column.
            Combined with an AND chain IN (...) partition-pruning clause when chains is non-empty.

        IMPORTANT: like build_chain_date_pred_filter, this macro uses return() instead of
        printing output to avoid recursion inside config() blocks.

        Args:
            lookback_days: int | none — sysdate-relative lookback window for Mode A. Ignored
                           in Mode C (absolute range takes precedence). None → baseline returns
                           1=1 (full-refresh) in Mode A.
            chains: list[str] — chain names. In Mode A, forwarded as fully_backfill_chains
                                (OR-clause semantics for chain backfill). In Mode C, emitted
                                as AND chain IN (...) (partition-pruning semantics). Names are
                                lowercased.
            start_date: str | none — ISO date string 'YYYY-MM-DD' for the lower bound.
            end_date: str | none — ISO date string 'YYYY-MM-DD' for the upper bound.
            date_column: str — defaults 'block_date'. Honored in Mode C. In Mode A, the
                               delegated baseline macro hardcodes 'block_date'; callers passing
                               a non-default date_column in Mode A get 'block_date' regardless.
                               #3917 will consolidate this inconsistency.

        Scope boundary — Mode A is convenience delegation, not full-feature:
            Callers wanting `only_run_chains` (the baseline macro's third argument — wraps the
            predicate in `AND chain IN (...)` for partition pruning) should call
            build_chain_date_pred_filter directly. This macro's Mode A forwards only `chains`
            (as fully_backfill_chains); it does not surface only_run_chains. Mode C's `chains`
            parameter fills the same partition-pruning role when an absolute range is in play.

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
            build_chain_date_range_pred_filter(7, chains=['ethereum'])
              → (dbt_internal_dest.block_date >= dateadd(day, -8, sysdate()::date)
                 OR dbt_internal_dest.chain IN ('ethereum'))

            build_chain_date_range_pred_filter(none)
              → 1=1

        Mode C examples:
            build_chain_date_range_pred_filter(
                7, start_date='2024-01-01', end_date='2024-07-01'
            )
              → dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01'

            build_chain_date_range_pred_filter(
                7, chains=['ethereum', 'polygon'],
                start_date='2024-01-01', end_date='2024-07-01'
            )
              → (dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01')
                AND dbt_internal_dest.chain IN ('ethereum', 'polygon')

            build_chain_date_range_pred_filter(7, start_date='2024-01-01')
              → dbt_internal_dest.block_date >= '2024-01-01'

            build_chain_date_range_pred_filter(7, end_date='2024-07-01')
              → dbt_internal_dest.block_date <= '2024-07-01'

        Usage (in a Phase 1 cube's config block):

            {% set lookback_days = get_lookback_days() %}
            {% set backfill_start = var('backfill_start_date', none) %}
            {% set backfill_end = var('backfill_end_date', none) %}
            {% set backfill_chains = var('backfill_chains', []) %}

            {{ config(
                materialized='incremental',
                incremental_predicates=[
                    build_chain_date_range_pred_filter(
                        lookback_days,
                        chains=backfill_chains,
                        start_date=backfill_start,
                        end_date=backfill_end
                    )
                ],
                ...
            ) }}

        Runtime invocation for bounded chain-sharded backfill:
            dbt run --select <cube> \
              --vars '{"backfill_chains": ["ethereum"],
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

    {%- if start_date is none and end_date is none -%}
        {#- Mode A: delegate verbatim to preserve baseline semantics.
            Only `chains` is forwarded (as fully_backfill_chains). Callers wanting the
            baseline's only_run_chains partition-pruning AND-clause should invoke
            build_chain_date_pred_filter directly — see docstring §Scope boundary. -#}
        {%- set delegated = build_chain_date_pred_filter(lookback_days, fully_backfill_chains=chains) -%}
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

        {%- if chains|length > 0 -%}
            {%- set chain_names = [] -%}
            {%- for chain in chains -%}
                {%- do chain_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do return("(" ~ date_clause ~ ") AND " ~ prefix ~ "chain IN (" ~ (chain_names|join(", ")) ~ ")") -%}
        {%- else -%}
            {%- do return(date_clause) -%}
        {%- endif -%}
    {%- endif -%}
{% endmacro %}
