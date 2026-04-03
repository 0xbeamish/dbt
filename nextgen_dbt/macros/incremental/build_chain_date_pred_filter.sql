{% macro build_chain_date_pred_filter(lookback_days, fully_backfill_chains=[], only_run_chains=[]) %}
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
            fully_backfill_chains: List of chain names to force full reprocessing (e.g., ["ethereum"])
            only_run_chains: When non-empty, adds AND chain IN (...) to enable partition pruning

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

        Example Output (lookback_days=3, no backfill):
            dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date)

        Example Output (lookback_days=3, backfill chains=["ethereum"]):
            dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date) OR dbt_internal_dest.chain IN ('ethereum')

        Example Output (lookback_days=3, only_run_chains=["ethereum", "kaia"]):
            (dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date)) AND dbt_internal_dest.chain IN ('ethereum', 'kaia')

        Example Output (lookback_days=none, i.e. --full-refresh):
            1=1

        Note:
            The dbt_internal_dest prefix is required by dbt's incremental_predicates feature.
            It refers to the target (destination) table during MERGE operations.
            The AND chain IN (...) clause enables Snowflake partition pruning on the clustering key.
    -#}
    {%- if lookback_days is none -%}
        {%- do return("1=1") -%}
    {%- else -%}
        {%- set prefix = "dbt_internal_dest." -%}

        {# Build list of OR clauses (date filter + backfill chains) #}
        {%- set clauses = [] -%}

        {# Always include date-based filter #}
        {%- do clauses.append(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate()::date)") -%}

        {# Add backfill chains if specified - filter directly on chain column #}
        {%- if fully_backfill_chains|length > 0 -%}
            {%- set chain_names = [] -%}
            {%- for chain in fully_backfill_chains -%}
                {%- do chain_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do clauses.append(prefix ~ "chain IN (" ~ (chain_names|join(", ")) ~ ")") -%}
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
