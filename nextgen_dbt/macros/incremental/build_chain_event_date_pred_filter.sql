{% macro build_chain_event_date_pred_filter(lookback_days, force_full_chains=[], force_full_events=[]) %}
    {#-
        Builds incremental predicate for MERGE operations on target table.
        Uses dbt_internal_dest alias required for incremental_predicates config.

        RELATIONSHIP TO CTE FILTER:
          - CTE filter (build_chain_event_date_cte_filter) filters SOURCE data
          - Pred filter (this macro) filters TARGET data during MERGE
          - CTE filter supports runtime mode for new chain/event detection
          - Pred filter does NOT need runtime mode because:
            * New chains have NO rows in target (all INSERTs, predicate irrelevant)
            * New events have NO rows in target (all INSERTs, predicate irrelevant)
            * Existing chains/events are covered by lookback + forced overrides

        IMPORTANT: This macro uses return() instead of printing output to avoid recursion
        in config blocks. Config evaluation re-renders printed output multiple times.

        When lookback_days is none (from get_lookback_days() on --full-refresh),
        returns 1=1 to scan all target data.

        Args:
            lookback_days: Number of days to look back (will add +1 for safety buffer), or none for all data
            force_full_chains: List of chain names to force full reprocessing (e.g., ["ethereum"])
            force_full_events: List of topic_0 hashes to force full reprocessing

        Returns:
            SQL predicate string with dbt_internal_dest prefix for use in incremental_predicates
            Or 1=1 when lookback_days is none

        Usage:
            {{ config(
                materialized="incremental",
                incremental_predicates=[
                    build_chain_event_date_pred_filter(lookback_days, force_full_chains, force_full_events)
                ]
            ) }}

        Example Output (lookback_days=3, no forced):
            dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date)

        Example Output (lookback_days=3, forced chains=["ethereum"]):
            dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date) OR dbt_internal_dest.chain IN ('ethereum')

        Example Output (lookback_days=none, i.e. --full-refresh):
            1=1

        Note:
            The dbt_internal_dest prefix is required by dbt's incremental_predicates feature.
            It refers to the target (destination) table during MERGE operations.
            The +1 buffer ensures edge records can match (CTE uses exact, pred uses +1).
    -#}
    {%- if lookback_days is none -%}
        {%- do return("1=1") -%}
    {%- else -%}
        {%- set prefix = "dbt_internal_dest." -%}

        {# Build list of clauses #}
        {%- set clauses = [] -%}

        {# Always include date-based filter with +1 buffer #}
        {%- do clauses.append(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate()::date)") -%}

        {# Add forced chains if specified - filter directly on chain column #}
        {%- if force_full_chains|length > 0 -%}
            {%- set chain_names = [] -%}
            {%- for chain in force_full_chains -%}
                {%- do chain_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do clauses.append(prefix ~ "chain IN (" ~ (chain_names|join(", ")) ~ ")") -%}
        {%- endif -%}

        {# Add forced event topics if specified #}
        {%- if force_full_events|length > 0 -%}
            {%- do clauses.append(prefix ~ "topic_0 IN ('" ~ (force_full_events|join("','")) ~ "')") -%}
        {%- endif -%}

        {# Return single string - DO NOT print output in config context #}
        {%- do return(clauses|join(" OR ")) -%}
    {%- endif -%}
{% endmacro %}
