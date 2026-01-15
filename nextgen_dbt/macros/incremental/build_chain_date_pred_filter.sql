{% macro build_chain_date_pred_filter(lookback_days, force_full_chains=[]) %}
    {#-
        Builds incremental predicate for MERGE operations on EVM fact tables.
        Uses dbt_internal_dest alias required for incremental_predicates config.

        IMPORTANT: This macro uses return() instead of printing output to avoid recursion
        in config blocks. Config evaluation re-renders printed output multiple times, causing
        "maximum recursion depth exceeded" errors.

        SIMPLIFIED: No registry dependency. Always returns safe date-based predicate.
        Source-side logic (build_evm_union_all_sql) handles new chain detection.

        Args:
            lookback_days: Number of days to look back (will add +1 for safety buffer)
            force_full_chains: List of chain names to force full reprocessing (e.g., ["ethereum"])

        Returns:
            SQL predicate string with dbt_internal_dest prefix for use in incremental_predicates

        Usage:
            {{ config(
                materialized="incremental",
                incremental_predicates=[
                    build_chain_date_pred_filter(lookback_days, force_full_chains)
                ]
            ) }}

        Example Output (lookback_days=3, no forced):
            dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())

        Example Output (lookback_days=3, forced chains=["ethereum"]):
            dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()) OR dbt_internal_dest.artemis_chain_id IN ('eip155:1')

        Note:
            The dbt_internal_dest prefix is required by dbt's incremental_predicates feature.
            It refers to the target (destination) table during MERGE operations.
    -#}
    {%- set prefix = "dbt_internal_dest." -%}
    {%- set chain_map = get_artemis_chain_id_map() -%}

    {# Build list of clauses #}
    {%- set clauses = [] -%}

    {# Always include date-based filter #}
    {%- do clauses.append(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate())") -%}

    {# Add forced chain IDs if specified #}
    {# NOTE: Must use static map (not runtime query) because this runs in config block at compile time #}
    {%- if force_full_chains|length > 0 -%}
        {%- set chain_ids = [] -%}
        {%- for chain in force_full_chains -%}
            {%- set chain_id = chain_map.get(chain) -%}
            {%- if chain_id is none -%}
                {{ exceptions.raise_compiler_error(
                    "force_full_chains contains '" ~ chain ~ "' but no chain_id mapping exists in get_artemis_chain_id_map(). " ~
                    "Add it to the macro or check spelling."
                ) }}
            {%- endif -%}
            {%- do chain_ids.append("'" ~ chain_id ~ "'") -%}
        {%- endfor -%}
        {%- do clauses.append(prefix ~ "artemis_chain_id IN (" ~ (chain_ids|join(", ")) ~ ")") -%}
    {%- endif -%}

    {# Return single string - DO NOT print output in config context #}
    {%- do return(clauses|join(" OR ")) -%}
{% endmacro %}
