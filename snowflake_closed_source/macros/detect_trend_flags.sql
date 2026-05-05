{% macro detect_streak(source_cte, group_cols, prefix, flag_name, min_count, date_range_end_expr, period_unit, recency_condition, direction='up') %}
{#
    Detects consecutive streaks using the gaps-and-islands pattern.
    Handles both growth and decline streaks via the direction parameter.
    Outputs 3 CTEs (with trailing comma): {prefix}_compare, {prefix}_groups, {prefix}_results.

    Args:
        source_cte:          Period-aggregated CTE name (e.g., 'weekly_data')
        group_cols:          List of entity+metric columns (e.g., ['domain', 'entity_id', 'METRIC_NAME'])
        prefix:              Unique CTE name prefix to avoid collisions (e.g., 'ws')
        flag_name:           Flag label in output (e.g., 'streak_weekly')
        min_count:           Minimum consecutive periods (e.g., 4)
        date_range_end_expr: SQL expression for the end date using MAX(period_start)
        period_unit:         'week', 'month', or 'quarter' — used in DATEDIFF continuity check
                             so a streak only counts adjacent periods (no gap skipping)
        recency_condition:   SQL HAVING clause ensuring streak is current + time-gated
        direction:           'up' for growth streaks, 'down' for decline streaks
#}
{% set group_str = group_cols | join(', ') %}
{% set partition = 'PARTITION BY ' ~ group_str ~ ' ORDER BY period_start' %}
{% set compare_op = '>' if direction == 'up' else '<' %}

{{ prefix }}_compare AS (
    SELECT
        *,
        LAG(period_value) OVER ({{ partition }}) as pv,
        CASE
            WHEN period_value {{ compare_op }} LAG(period_value) OVER ({{ partition }})
             AND DATEDIFF('{{ period_unit }}', LAG(period_start) OVER ({{ partition }}), period_start) = 1
            THEN 1
            ELSE 0
        END as is_streak
    FROM {{ source_cte }}
),

{{ prefix }}_groups AS (
    SELECT
        *,
        SUM(CASE WHEN is_streak = 0 THEN 1 ELSE 0 END)
            OVER ({{ partition }}) as sg
    FROM {{ prefix }}_compare
    WHERE pv IS NOT NULL
),

{{ prefix }}_results AS (
    SELECT
        {{ group_str }},
        ANY_VALUE(metric_type) as metric_type,
        ANY_VALUE(unit) as unit,
        '{{ flag_name }}' as flag,
        COUNT(*) as streak_length,
        COALESCE(MIN_BY(pv, period_start), MIN_BY(period_value, period_start)) as start_value,
        MAX_BY(period_value, period_start) as end_value,
        MIN(period_start)::DATE as period_start_date,
        ({{ date_range_end_expr }})::DATE as period_end_date,
        MIN(period_start)::VARCHAR || ' to ' || {{ date_range_end_expr }} as date_range
    FROM {{ prefix }}_groups
    WHERE is_streak = 1
    GROUP BY {{ group_str }}, sg
    HAVING COUNT(*) >= {{ min_count }}
       AND {{ recency_condition }}
),
{% endmacro %}


{% macro detect_accel(source_cte, group_cols, prefix, flag_name, min_count, date_range_end_expr, duration_unit, period_unit, recency_condition) %}
{#
    Detects acceleration: consecutive periods where growth rate is positive AND increasing.
    Outputs 4 CTEs (with trailing comma): {prefix}_growth, {prefix}_accel, {prefix}_groups, {prefix}_results.

    Args:
        source_cte:          Period-aggregated CTE name (e.g., 'weekly_data')
        group_cols:          List of entity+metric columns (e.g., ['domain', 'entity_id', 'METRIC_NAME'])
        prefix:              Unique CTE name prefix to avoid collisions (e.g., 'wa')
        flag_name:           Flag label in output (e.g., 'accel_weekly')
        min_count:           Minimum consecutive accelerating periods (e.g., 4)
        date_range_end_expr: SQL expression for the end date using MAX(period_start)
        duration_unit:       Display label for date range suffix (e.g., 'weeks', 'months', 'quarters')
        period_unit:         'week', 'month', or 'quarter' — used in DATEDIFF continuity check
                             so a streak only counts adjacent periods (no gap skipping)
        recency_condition:   SQL HAVING clause ensuring streak is current + time-gated
#}
{% set group_str = group_cols | join(', ') %}
{% set partition = 'PARTITION BY ' ~ group_str ~ ' ORDER BY period_start' %}

{{ prefix }}_growth AS (
    SELECT
        *,
        LAG(period_value) OVER ({{ partition }}) as pv,
        {# Unrounded — rounding before the > comparison in is_accel would
           collapse genuine accelerations whose week-over-week growth
           deltas live below 0.01%. #}
        CASE
            WHEN LAG(period_value) OVER ({{ partition }}) > 0
             AND DATEDIFF('{{ period_unit }}', LAG(period_start) OVER ({{ partition }}), period_start) = 1
            THEN
                (period_value - LAG(period_value) OVER ({{ partition }}))
                / LAG(period_value) OVER ({{ partition }}) * 100
            ELSE NULL
        END as growth_pct
    FROM {{ source_cte }}
),

{{ prefix }}_accel AS (
    SELECT
        *,
        growth_pct - LAG(growth_pct) OVER ({{ partition }}) as accel,
        CASE
            WHEN growth_pct > LAG(growth_pct) OVER ({{ partition }})
                 AND growth_pct > 0
                 AND LAG(growth_pct) OVER ({{ partition }}) > 0
                 AND DATEDIFF('{{ period_unit }}', LAG(period_start) OVER ({{ partition }}), period_start) = 1
            THEN 1
            ELSE 0
        END as is_accel
    FROM {{ prefix }}_growth
    WHERE growth_pct IS NOT NULL
),

{{ prefix }}_groups AS (
    SELECT
        *,
        SUM(CASE WHEN is_accel = 0 THEN 1 ELSE 0 END)
            OVER ({{ partition }}) as ag
    FROM {{ prefix }}_accel
    WHERE accel IS NOT NULL
),

{{ prefix }}_results AS (
    SELECT
        {{ group_str }},
        ANY_VALUE(metric_type) as metric_type,
        ANY_VALUE(unit) as unit,
        '{{ flag_name }}' as flag,
        COUNT(*) as streak_length,
        COALESCE(MIN_BY(pv, period_start), MIN_BY(period_value, period_start)) as start_value,
        MAX_BY(period_value, period_start) as end_value,
        MIN(period_start)::DATE as period_start_date,
        ({{ date_range_end_expr }})::DATE as period_end_date,
        MIN(period_start)::VARCHAR || ' to ' || {{ date_range_end_expr }}
            || ' (' || COUNT(*) || ' {{ duration_unit }})' as date_range
    FROM {{ prefix }}_groups
    WHERE is_accel = 1
    GROUP BY {{ group_str }}, ag
    HAVING COUNT(*) >= {{ min_count }}
       AND {{ recency_condition }}
),
{% endmacro %}
