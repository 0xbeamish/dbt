{% macro detect_equity_streak(source_cte, group_cols, prefix, flag_name, min_count, direction='up') %}
{#
    Equity-specific streak detection.

    Differs from detect_streak:
    - Quarterly grain only.
    - Date-continuity check: a streak only continues across consecutive
      quarters (DATEDIFF('quarter', LAG(period_start), period_start) = 1).
      Metrics with Q4 gaps (~30% of distinct metrics) produce shorter
      intra-year streaks rather than spurious cross-gap streaks.
    - Per-ticker recency gate: streak must end at this ticker's latest
      reported quarter to fire.

    Args:
        source_cte:  CTE name with equity rows (see detect_equity_extreme)
        group_cols:  e.g., ['domain', 'entity_id', 'metric_name']
        prefix:      unique CTE prefix (e.g., 'eq_s' for streaks, 'eq_d' for decline)
        flag_name:   output flag label, e.g., 'streak_quarterly'
        min_count:   minimum consecutive quarters (e.g., 3)
        direction:   'up' for growth streaks, 'down' for decline streaks

    Output CTEs (with trailing comma):
        {prefix}_compare, {prefix}_groups, {prefix}_latest, {prefix}_results
#}

{% set group_str = group_cols | join(', ') %}
{% set partition = 'PARTITION BY ' ~ group_str ~ ' ORDER BY period_start' %}
{% set compare_op = '>' if direction == 'up' else '<' %}

{{ prefix }}_compare AS (
    SELECT
        *,
        LAG(period_value) OVER ({{ partition }}) AS pv,
        LAG(period_start) OVER ({{ partition }}) AS prior_period_start,
        CASE
            WHEN period_value {{ compare_op }} LAG(period_value) OVER ({{ partition }})
             AND DATEDIFF('quarter', LAG(period_start) OVER ({{ partition }}), period_start) = 1
            THEN 1
            ELSE 0
        END AS is_streak
    FROM {{ source_cte }}
),

{{ prefix }}_groups AS (
    SELECT
        *,
        SUM(CASE WHEN is_streak = 0 THEN 1 ELSE 0 END)
            OVER ({{ partition }}) AS sg
    FROM {{ prefix }}_compare
    WHERE pv IS NOT NULL
),

{{ prefix }}_latest AS (
    SELECT {{ group_str }}, MAX(period_start) AS latest_period_start
    FROM {{ source_cte }}
    GROUP BY {{ group_str }}
),

{{ prefix }}_results AS (
    SELECT
        g.{{ group_cols | join(', g.') }},
        ANY_VALUE(g.metric_type)                     AS metric_type,
        ANY_VALUE(g.unit)                            AS unit,
        '{{ flag_name }}'                            AS flag,
        COUNT(*)                                     AS streak_length,
        COALESCE(MIN_BY(g.pv, g.period_start), MIN_BY(g.period_value, g.period_start))
                                                     AS start_value,
        MAX_BY(g.period_value, g.period_start)       AS end_value,
        MIN(g.period_start)::DATE                    AS period_start_date,
        MAX(g.period_end_date)::DATE                 AS period_end_date,
        MAX(g.fiscal_year)                           AS fiscal_year_end,
        MAX_BY(g.fiscal_period, g.period_start)      AS fiscal_period_end,
        MAX_BY(g.report_date, g.period_start)        AS latest_report_date,
        MIN(g.period_start)::VARCHAR
            || ' to ' || MAX(g.period_start)::VARCHAR
            || ' (' || COUNT(*) || ' quarters)'      AS date_range
    FROM {{ prefix }}_groups g
    INNER JOIN {{ prefix }}_latest l
      ON {% for col in group_cols %}g.{{ col }} = l.{{ col }}{% if not loop.last %} AND {% endif %}{% endfor %}
    WHERE g.is_streak = 1
    GROUP BY g.{{ group_cols | join(', g.') }}, g.sg, l.latest_period_start
    HAVING COUNT(*) >= {{ min_count }}
       AND MAX(g.period_start) = ANY_VALUE(l.latest_period_start)
),
{% endmacro %}
