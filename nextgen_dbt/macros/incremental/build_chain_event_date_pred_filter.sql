{% macro build_chain_event_date_pred_filter(lookback_days, fully_backfill_chains=[], only_run_chains=[], detected_events_table=none) %}
    {#-
        Builds incremental predicate for delete+insert operations on target table.
        Uses dbt_internal_dest alias required for incremental_predicates config.

        ROLE IN DELETE+INSERT:
          The pred filter is a ROW-LEVEL AND condition on the DELETE:
            DELETE FROM target WHERE (unique_key) IN (staging) AND <pred_filter>

          It acts as a mode switch:
            - Lookback dates: block_date >= -N matches ALL rows → full partition replace
            - Historical dates: (topic_0, itc) IN (bridge) matches ONLY backfill rows →
              surgical replace, other events on that date preserved

          Without the event clause, historical dates either get duplicates (current bug)
          or data loss (if date clause is removed entirely).

        BRIDGE TABLE:
          detected_events_table references a session temp table created by
          create_detected_events_bridge() in the model's execute block (Phase 1b).
          This bridges execute-time detection results into parse-time SQL strings.
          Both CTE and pred filter reference the same table — single source of truth.

        IMPORTANT: This macro uses return() instead of printing output to avoid recursion
        in config blocks. Config evaluation re-renders printed output multiple times.

        When lookback_days is none (from get_lookback_days() on --full-refresh),
        returns 1=1 to scan all target data.

        Args:
            lookback_days: Number of days to look back (will add +1 for safety buffer), or none for all data
            fully_backfill_chains: List of chain names to force full reprocessing (e.g., ["ethereum"])
            only_run_chains: When non-empty, adds AND clause for partition pruning
            detected_events_table: Name of session temp table with (topic_zero, indexed_topic_count) pairs

        Returns:
            SQL predicate string with dbt_internal_dest prefix for use in incremental_predicates
            Or 1=1 when lookback_days is none

        Usage:
            {{ config(
                materialized="incremental",
                incremental_predicates=[
                    build_chain_event_date_pred_filter(
                        lookback_days, fully_backfill_chains, only_run_chains,
                        detected_events_table='_de_detected_events'
                    )
                ]
            ) }}
    -#}
    {#- Defensive shape enforcement: fail loud if caller passed a bare string or mapping. -#}
    {%- set fully_backfill_chains = require_string_list(fully_backfill_chains, 'fully_backfill_chains') -%}
    {%- set only_run_chains = require_string_list(only_run_chains, 'only_run_chains') -%}

    {%- if lookback_days is none -%}
        {%- if only_run_chains|length > 0 -%}
            {%- set only_names = [] -%}
            {%- for chain in only_run_chains -%}
                {%- do only_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do return("dbt_internal_dest.chain IN (" ~ (only_names|join(", ")) ~ ")") -%}
        {%- else -%}
            {%- do return("1=1") -%}
        {%- endif -%}
    {%- else -%}
        {%- set prefix = "dbt_internal_dest." -%}

        {# Build list of OR clauses #}
        {%- set clauses = [] -%}

        {# Always include date-based filter with +1 buffer #}
        {%- do clauses.append(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate()::date)") -%}

        {# Add backfill chains if specified - filter directly on chain column #}
        {%- if fully_backfill_chains|length > 0 -%}
            {%- set chain_names = [] -%}
            {%- for chain in fully_backfill_chains -%}
                {%- do chain_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do clauses.append(prefix ~ "chain IN (" ~ (chain_names|join(", ")) ~ ")") -%}
        {%- endif -%}

        {# Bridge table subquery for backfill events (manual + auto-detected).
           Evaluated by Snowflake at DELETE time, not by dbt at parse time. #}
        {%- if detected_events_table is not none -%}
            {%- do clauses.append(
                "(" ~ prefix ~ "topic_0, " ~ prefix ~ "indexed_topic_count) IN ("
                ~ "SELECT topic_zero, indexed_topic_count FROM " ~ detected_events_table ~ ")"
            ) -%}
        {%- endif -%}

        {# Build the base predicate from OR clauses #}
        {%- set base_pred = clauses|join(" OR ") -%}

        {# Wrap with only_run_chains AND clause for partition pruning #}
        {%- if only_run_chains|length > 0 -%}
            {%- set only_names = [] -%}
            {%- for chain in only_run_chains -%}
                {%- do only_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do return("(" ~ base_pred ~ ") AND " ~ prefix ~ "chain IN (" ~ (only_names|join(", ")) ~ ")") -%}
        {%- else -%}
            {%- do return("(" ~ base_pred ~ ")") -%}
        {%- endif -%}
    {%- endif -%}
{% endmacro %}
