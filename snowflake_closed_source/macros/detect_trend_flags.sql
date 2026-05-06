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
{% if period_unit == 'day' %}
{{ exceptions.raise_compiler_error(
    "detect_streak does not support period_unit='day'. The gap filter would
    suppress legitimate weekend / holiday gaps in daily metrics. Use
    detect_extreme for daily ATH/ATL, or extend this macro with a daily
    exemption following the pattern in detect_extreme.sql before passing
    period_unit='day'."
) }}
{% endif %}

{% set group_str = group_cols | join(', ') %}
{% set partition = 'PARTITION BY ' ~ group_str ~ ' ORDER BY period_start' %}
{% set compare_op = '>' if direction == 'up' else '<' %}

{# Drop entity-metrics whose period history has any gap. A flag fired
   on a sparse / interrupted source would render with a visibly broken
   sparkline on the FE — even when the streak math itself is correct —
   eroding customer trust. The rule is categorical (any gap = drop) so
   surviving flags always render as gap-free charts.

   COUNT(*) in the window matches COUNT(DISTINCT period_start) here
   because the source CTE comes from agg_trend_period_data, which GROUP
   BYs (entity, metric, metric_type, unit, horizon, period_start) — so
   period_start is unique within each entity-metric partition. Window
   functions let us scan the source once instead of joining it to a
   GROUP BY subquery (which would scan twice). #}
{{ prefix }}_continuous AS (
    SELECT * EXCLUDE (_actual_count, _expected_count)
    FROM (
        SELECT
            *,
            COUNT(*) OVER (PARTITION BY {{ group_str }}) AS _actual_count,
            DATEDIFF('{{ period_unit }}',
                MIN(period_start) OVER (PARTITION BY {{ group_str }}),
                MAX(period_start) OVER (PARTITION BY {{ group_str }})
            ) + 1 AS _expected_count
        FROM {{ source_cte }}
    )
    WHERE _actual_count = _expected_count
),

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
    FROM {{ prefix }}_continuous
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
{% if period_unit == 'day' %}
{{ exceptions.raise_compiler_error(
    "detect_accel does not support period_unit='day'. The gap filter would
    suppress legitimate weekend / holiday gaps in daily metrics. Daily
    acceleration detection isn't a current use case; if it becomes one,
    extend this macro with a daily exemption following the pattern in
    detect_extreme.sql before passing period_unit='day'."
) }}
{% endif %}

{% set group_str = group_cols | join(', ') %}
{% set partition = 'PARTITION BY ' ~ group_str ~ ' ORDER BY period_start' %}

{# Drop entity-metrics whose period history has any gap. See detect_streak
   for the full rationale and a note on why COUNT(*) suffices for the
   window-function form — applies symmetrically here so accel cards never
   render on a sparse / interrupted source. #}
{{ prefix }}_continuous AS (
    SELECT * EXCLUDE (_actual_count, _expected_count)
    FROM (
        SELECT
            *,
            COUNT(*) OVER (PARTITION BY {{ group_str }}) AS _actual_count,
            DATEDIFF('{{ period_unit }}',
                MIN(period_start) OVER (PARTITION BY {{ group_str }}),
                MAX(period_start) OVER (PARTITION BY {{ group_str }})
            ) + 1 AS _expected_count
        FROM {{ source_cte }}
    )
    WHERE _actual_count = _expected_count
),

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
    FROM {{ prefix }}_continuous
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
