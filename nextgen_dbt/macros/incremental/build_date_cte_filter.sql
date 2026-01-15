{% macro build_date_cte_filter(
    date_column='block_date',
    lookback_days=3
) %}
    {#-
        Date-based incremental filtering using sysdate() (FILTER ONLY - no is_incremental).

        Uses sysdate() as reference point for consistent, predictable behavior.
        CTE filters use exact lookback_days (no buffer) while predicate uses +1 buffer.
        This ensures predicate opens a slightly wider window for safe MERGE matching.

        IMPORTANT: This macro does NOT check is_incremental(). The calling model must
        wrap this in {% if is_incremental() %} to follow best practices.

        Args:
            date_column: Name of the date or timestamp column to filter on (default: 'block_date')
            lookback_days: Number of days to look back (default: 3)

        Returns:
            SQL filter condition: date_column >= sysdate() - lookback_days

        Usage:
            {% if is_incremental() %}
                where {{ build_date_cte_filter('block_date', lookback_days=3) }}
            {% endif %}

        Example Output (lookback_days=3):
            block_date >= dateadd(day, -3, sysdate())

        Safety Design:
            - CTE filter (source): Uses exact lookback_days
            - Predicate (target): Uses lookback_days + 1
            - Result: Target window is 1 day wider, ensuring edge records can match

        For backfills after missed runs:
            dbt run --select model --vars '{"lookback_days": 30}'
    -#}
    {{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate())
{% endmacro %}
