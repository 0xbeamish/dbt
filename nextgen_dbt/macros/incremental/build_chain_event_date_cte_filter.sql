{% macro build_chain_event_date_cte_filter(lookback_days, force_full_chains, force_full_events, table_alias=none) %}
    {#-
        Builds WHERE clause filter for CTEs querying tables with date-based incremental logic.
        Handles standard lookback window plus forced chain/event reprocessing.

        CTE filters use exact lookback_days (no buffer) while predicate uses +1 buffer.
        This ensures predicate opens a slightly wider window for safe MERGE matching.

        When lookback_days is none (from get_lookback_days() on --full-refresh),
        returns 1=1 to load all data.

        SIMPLIFIED: No subquery needed for chains. Filters directly on `chain` column.

        Args:
            lookback_days: Number of days to look back (exact, no buffer added), or none for all data
            force_full_chains: List of chain names to force full reprocessing (e.g., ["ethereum"])
            force_full_events: List of topic_0 hashes to force full reprocessing
            table_alias: Optional table alias prefix (e.g., "e" → "e.block_date")

        Returns:
            SQL WHERE clause conditions (without "WHERE" keyword)
            Or 1=1 when lookback_days is none

        Usage:
            -- Without table alias:
            where {{ build_chain_event_date_cte_filter(lookback_days, [], []) }}

            -- With table alias:
            where {{ build_chain_event_date_cte_filter(lookback_days, [], [], 'e') }}

            -- With forced chains:
            where {{ build_chain_event_date_cte_filter(lookback_days, ["ethereum", "kaia"], []) }}

            -- With forced events:
            where {{ build_chain_event_date_cte_filter(lookback_days, [], ["0xddf252ad..."]) }}

        Example Output (lookback_days=3, no forced, no alias):
            block_date >= dateadd(day, -3, sysdate()::date)

        Example Output (lookback_days=3, forced chains=["ethereum"], alias='e'):
            e.block_date >= dateadd(day, -3, sysdate()::date)
            OR e.chain IN ('ethereum')

        Example Output (lookback_days=3, forced events=["0xabc..."], no alias):
            block_date >= dateadd(day, -3, sysdate()::date)
            OR topic_0 IN ('0xabc...')

        Example Output (lookback_days=none, i.e. --full-refresh):
            1=1

        Safety Design:
            - CTE filter (source): Uses exact lookback_days
            - Predicate (target): Uses lookback_days + 1
            - Result: Target window is 1 day wider, ensuring edge records can match
    -#}
    {%- if lookback_days is none -%}
    1=1
    {%- else -%}
    {%- set prefix = table_alias ~ "." if table_alias else "" -%}
    {{ prefix }}block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    {% if force_full_chains|length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (force_full_chains | map('lower') | list | join("', '")) ~ "'" }})
    {% endif %}
    {% if force_full_events|length > 0 %}
    OR {{ prefix }}topic_0 IN ({{ get_forced_event_topics_sql(force_full_events) }})
    {% endif %}
    {%- endif -%}
{% endmacro %}

  