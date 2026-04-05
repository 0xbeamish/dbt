{% macro build_chain_event_date_pred_filter(lookback_days, fully_backfill_chains=[], fully_backfill_events=[], only_run_chains=[]) %}
    {#-
        Builds incremental predicate for delete+insert operations on target table.
        Uses dbt_internal_dest alias required for incremental_predicates config.

        RELATIONSHIP TO CTE FILTER:
          - CTE filter (build_chain_event_date_cte_filter) filters SOURCE data
          - Pred filter (this macro) filters TARGET data during DELETE
          - Both must align on detected topic_0s to prevent duplicates:
            Historical dates with detected events need DELETE + INSERT, not just INSERT

        DELETE+INSERT behavior:
          DELETE FROM target WHERE (unique_key_cols) IN (staging) AND <predicates>
          INSERT INTO target SELECT * FROM staging
          - Predicates restrict DELETE — historical partitions protected when outside predicate window
          - INSERT is unconditional (all staging rows)
          - For detected topic_0s: pred must include them so DELETE can remove old versions

        IMPORTANT: This macro uses return() instead of printing output to avoid recursion
        in config blocks. Config evaluation re-renders printed output multiple times.

        When lookback_days is none (from get_lookback_days() on --full-refresh),
        returns 1=1 to scan all target data.

        Args:
            lookback_days: Number of days to look back (will add +1 for safety buffer), or none for all data
            fully_backfill_chains: List of chain names to force full reprocessing (e.g., ["ethereum"])
            fully_backfill_events: List of topic_0 hashes to force full reprocessing
            only_run_chains: When non-empty, adds AND clause for partition pruning

        Returns:
            SQL predicate string with dbt_internal_dest prefix for use in incremental_predicates
            Or 1=1 when lookback_days is none

        Usage:
            {{ config(
                materialized="incremental",
                incremental_predicates=[
                    build_chain_event_date_pred_filter(lookback_days, fully_backfill_chains, fully_backfill_events, only_run_chains)
                ]
            ) }}
    -#}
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

        {# Add backfill event topics if specified #}
        {%- if fully_backfill_events|length > 0 -%}
            {%- do clauses.append(format_event_identifier_filter(fully_backfill_events, prefix ~ 'topic_0', prefix ~ 'indexed_topic_count')) -%}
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
