{% macro build_date_cte_filter(
    date_column='block_date',
    lookback_days=3
) %}
    {#-
        Date-based incremental filtering using sysdate()::date.

        Uses sysdate()::date as reference point for consistent, predictable behavior.
        CTE filters use exact lookback_days (no buffer) while predicate uses +1 buffer.
        This ensures predicate opens a slightly wider window for safe MERGE matching.

        When lookback_days is none (from get_lookback_days() on --full-refresh),
        returns 1=1 to load all data.

        Args:
            date_column: Name of the date or timestamp column to filter on (default: 'block_date')
            lookback_days: Number of days to look back, or none for all data (default: 3)

        Returns:
            SQL filter condition: date_column >= sysdate()::date - lookback_days
            Or 1=1 when lookback_days is none

        Usage:
            {% set lookback_days = get_lookback_days() %}
            where {{ build_date_cte_filter('block_date', lookback_days=lookback_days) }}

        Example Output (lookback_days=3):
            block_date >= dateadd(day, -3, sysdate()::date)

        Example Output (lookback_days=none, i.e. --full-refresh):
            1=1

        Safety Design:
            - CTE filter (source): Uses exact lookback_days
            - Predicate (target): Uses lookback_days + 1
            - Result: Target window is 1 day wider, ensuring edge records can match

        For backfills after missed runs:
            dbt run --select model --vars '{"lookback_days": 30}'
    -#}
    {%- if lookback_days is none -%}
    1=1
    {%- else -%}
    {{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    {%- endif -%}
{% endmacro %}
