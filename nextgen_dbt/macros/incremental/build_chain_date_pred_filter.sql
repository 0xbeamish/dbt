{% macro build_chain_date_pred_filter(lookback_days, force_full_chains=[]) %}
    {#-
        Builds incremental predicate for MERGE operations on EVM fact tables.
        Uses dbt_internal_dest alias required for incremental_predicates config.

        IMPORTANT: This macro uses return() instead of printing output to avoid recursion
        in config blocks. Config evaluation re-renders printed output multiple times, causing
        "maximum recursion depth exceeded" errors.

        SIMPLIFIED: No registry dependency or chain ID mapping. Filters directly on `chain` column.
        Source-side logic (build_evm_union_all_sql) handles new chain detection.

        When lookback_days is none (from get_lookback_days() on --full-refresh),
        returns 1=1 to scan all target data.

        Args:
            lookback_days: Number of days to look back (will add +1 for safety buffer), or none for all data
            force_full_chains: List of chain names to force full reprocessing (e.g., ["ethereum"])

        Returns:
            SQL predicate string with dbt_internal_dest prefix for use in incremental_predicates
            Or 1=1 when lookback_days is none

        Usage:
            {{ config(
                materialized="incremental",
                incremental_predicates=[
                    build_chain_date_pred_filter(lookback_days, force_full_chains)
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
    -#}
    {%- if lookback_days is none -%}
        {%- do return("1=1") -%}
    {%- else -%}
        {%- set prefix = "dbt_internal_dest." -%}

        {# Build list of clauses #}
        {%- set clauses = [] -%}

        {# Always include date-based filter #}
        {%- do clauses.append(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate()::date)") -%}

        {# Add forced chains if specified - filter directly on chain column #}
        {%- if force_full_chains|length > 0 -%}
            {%- set chain_names = [] -%}
            {%- for chain in force_full_chains -%}
                {%- do chain_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do clauses.append(prefix ~ "chain IN (" ~ (chain_names|join(", ")) ~ ")") -%}
        {%- endif -%}

        {# Return single string - DO NOT print output in config context #}
        {%- do return(clauses|join(" OR ")) -%}
    {%- endif -%}
{% endmacro %}
