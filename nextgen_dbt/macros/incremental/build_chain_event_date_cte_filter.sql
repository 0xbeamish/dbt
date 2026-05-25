{% macro build_chain_event_date_cte_filter(
    lookback_days,
    fully_backfill_chains=[],
    date_column='block_date',
    table_alias=none,
    only_run_chains=[],
    itc_expression='indexed_topic_count',
    detected_events_table=none
) %}
    {#-
        Builds WHERE clause filter for CTEs with date-based incremental logic.
        Paired with build_chain_event_date_pred_filter (target-side DELETE predicate).

        Pure filter generator — no detection logic, no run_query() calls.
        All detection (chains and events) happens in the model's Phase 1b execute block.

        Supports:
          - Standard lookback window filtering
          - Backfill chain overrides (via fully_backfill_chains)
          - Backfill event overrides via detected_events_table (bridge temp table)
          - only_run_chains: Restricts processing to specific chains

        EVENT BACKFILL:
          detected_events_table references a session temp table created by
          create_detected_events_bridge(). Both CTE and pred filter reference
          the same table — single source of truth for event backfill.

        When lookback_days is none (--full-refresh), returns 1=1 to load all data.

        Args:
            lookback_days: Number of days to look back (exact, no buffer added), or none for all data
            fully_backfill_chains: List of chain names to force full reprocessing
            date_column: Column name for date filtering (default: 'block_date')
            table_alias: Optional table alias prefix (e.g., "e" → "e.block_date")
            only_run_chains: List of chain names to restrict processing to (default: [])
            itc_expression: Column or expression for indexed_topic_count
            detected_events_table: Name of session temp table with (topic_zero, indexed_topic_count) pairs

        Returns:
            SQL WHERE clause conditions (without "WHERE" keyword)
    -#}
    {#- Defensive shape enforcement: fail loud if caller passed a bare string or mapping. -#}
    {%- set fully_backfill_chains = require_string_list(fully_backfill_chains, 'fully_backfill_chains') -%}
    {%- set only_run_chains = require_string_list(only_run_chains, 'only_run_chains') -%}

    {%- set prefix = table_alias ~ "." if table_alias else "" -%}

    {#- Determine if we're in incremental mode, handling run-operation context where 'this' is undefined -#}
    {%- if this is defined -%}
        {%- set in_incremental_mode = is_incremental() -%}
    {%- else -%}
        {%- set in_incremental_mode = lookback_days is not none -%}
    {%- endif -%}

    {%- if not in_incremental_mode or lookback_days is none -%}
    {#- Full refresh or no lookback: load all data, but still restrict to only_run_chains if set -#}
    {%- if only_run_chains | length > 0 -%}
    {{ prefix }}chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
    {%- else -%}
    1=1
    {%- endif -%}
    {%- else -%}

        {#- Generate WHERE clause -#}
        {%- set has_or_clauses = (fully_backfill_chains | length > 0) or (detected_events_table is not none) -%}
        {%- if has_or_clauses %}
    (
        {%- endif %}
    (
        {{ prefix }}{{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    )
        {%- if fully_backfill_chains | length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (fully_backfill_chains | map('lower') | list | join("', '")) ~ "'" }})
        {%- endif %}
        {%- if detected_events_table is not none %}
    OR ({{ prefix }}topic_0, {{ prefix }}{{ itc_expression }}) IN (
        SELECT topic_zero, indexed_topic_count FROM {{ detected_events_table }}
    )
        {%- endif %}
        {%- if has_or_clauses %}
    )
        {%- endif %}
        {%- if only_run_chains | length > 0 %}
    AND {{ prefix }}chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
        {%- endif %}
    {%- endif -%}
{% endmacro %}
