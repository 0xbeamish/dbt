{% macro build_chain_date_cte_filter(lookback_days, fully_backfill_chains=[], table_alias=none) %}
    {#-
        Builds WHERE clause filter for CTEs querying EVM fact tables with date-based incremental logic.
        Handles standard lookback window plus backfill chain reprocessing.

        CTE filters use exact lookback_days (no buffer) while predicate uses +1 buffer.
        This ensures predicate opens a slightly wider window for safe MERGE matching.

        When lookback_days is none (from get_lookback_days() on --full-refresh),
        returns 1=1 to load all data.

        Args:
            lookback_days: Number of days to look back (exact, no buffer added), or none for all data
            fully_backfill_chains: List of chain names to force full reprocessing (e.g., ["ethereum", "kaia"])
            table_alias: Optional table alias prefix (e.g., "gb" → "gb.block_date")

        Returns:
            SQL WHERE clause conditions (without "WHERE" keyword)
            Or 1=1 when lookback_days is none

        Usage:
            -- Without table alias:
            where {{ build_chain_date_cte_filter(lookback_days, []) }}

            -- With table alias:
            where {{ build_chain_date_cte_filter(lookback_days, [], 'gb') }}

            -- With backfill chains:
            where {{ build_chain_date_cte_filter(lookback_days, ["ethereum", "kaia"]) }}

        Example Output (lookback_days=3, no backfill, no alias):
            block_date >= dateadd(day, -3, sysdate()::date)

        Example Output (lookback_days=3, backfill chains=["ethereum"], alias='gb'):
            gb.block_date >= dateadd(day, -3, sysdate()::date)
            OR gb.chain IN ('ethereum')

        Example Output (lookback_days=none, i.e. --full-refresh):
            1=1

        Safety Design:
            - CTE filter (source): Uses exact lookback_days
            - Predicate (target): Uses lookback_days + 1
            - Result: Target window is 1 day wider, ensuring edge records can match
    -#}
    {#- Defensive shape enforcement: fail loud if caller passed a bare string or mapping. -#}
    {%- set fully_backfill_chains = require_string_list(fully_backfill_chains, 'fully_backfill_chains') -%}

    {%- if lookback_days is none -%}
    1=1
    {%- else -%}
    {%- set prefix = table_alias ~ "." if table_alias else "" -%}
    {{ prefix }}block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    {% if fully_backfill_chains|length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (fully_backfill_chains | map('lower') | list | join("', '")) ~ "'" }})
    {% endif %}
    {%- endif -%}
{% endmacro %}
