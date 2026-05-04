{% macro detect_equity_accel(source_cte, group_cols, prefix, flag_name, min_count) %}
{#
    Equity-specific acceleration detection.

    Detects N consecutive quarters where the QoQ growth rate is itself rising.
    Same continuity + per-ticker recency rules as detect_equity_streak.

    Args:
        source_cte:  CTE name with equity rows
        group_cols:  identity cols
        prefix:      unique CTE prefix (e.g., 'eq_a')
        flag_name:   e.g., 'accel_quarterly'
        min_count:   minimum consecutive accelerating quarters (e.g., 3)

    Output CTEs (with trailing comma):
        {prefix}_growth, {prefix}_accel, {prefix}_groups, {prefix}_latest, {prefix}_results
#}

{% set group_str = group_cols | join(', ') %}
{% set partition = 'PARTITION BY ' ~ group_str ~ ' ORDER BY period_start' %}

{{ prefix }}_growth AS (
    SELECT
        *,
        LAG(period_value) OVER ({{ partition }}) AS pv,
        LAG(period_start) OVER ({{ partition }}) AS prior_period_start,
        CASE
            WHEN LAG(period_value) OVER ({{ partition }}) > 0
             AND DATEDIFF('quarter', LAG(period_start) OVER ({{ partition }}), period_start) = 1
            THEN ROUND(
                (period_value - LAG(period_value) OVER ({{ partition }}))
                / LAG(period_value) OVER ({{ partition }}) * 100,
                2
            )
            ELSE NULL
        END AS growth_pct
    FROM {{ source_cte }}
),

{{ prefix }}_accel AS (
    SELECT
        *,
        growth_pct - LAG(growth_pct) OVER ({{ partition }}) AS accel,
        CASE
            WHEN growth_pct > LAG(growth_pct) OVER ({{ partition }})
             AND growth_pct > 0
             AND LAG(growth_pct) OVER ({{ partition }}) > 0
             AND DATEDIFF('quarter', LAG(period_start) OVER ({{ partition }}), period_start) = 1
            THEN 1
            ELSE 0
        END AS is_accel
    FROM {{ prefix }}_growth
    WHERE growth_pct IS NOT NULL
),

{{ prefix }}_groups AS (
    SELECT
        *,
        SUM(CASE WHEN is_accel = 0 THEN 1 ELSE 0 END)
            OVER ({{ partition }}) AS ag
    FROM {{ prefix }}_accel
    WHERE accel IS NOT NULL
),

{{ prefix }}_latest AS (
    SELECT {{ group_str }}, MAX(period_start) AS latest_period_start
    FROM {{ source_cte }}
    GROUP BY {{ group_str }}
),

{{ prefix }}_results AS (
    SELECT
        g.{{ group_cols | join(', g.') }},
        ANY_VALUE(g.metric_type)                AS metric_type,
        ANY_VALUE(g.unit)                       AS unit,
        '{{ flag_name }}'                       AS flag,
        COUNT(*)                                AS streak_length,
        COALESCE(MIN_BY(g.pv, g.period_start), MIN_BY(g.period_value, g.period_start))
                                                AS start_value,
        MAX_BY(g.period_value, g.period_start)  AS end_value,
        MIN(g.period_start)::DATE               AS period_start_date,
        MAX(g.period_end_date)::DATE            AS period_end_date,
        MAX(g.fiscal_year)                      AS fiscal_year_end,
        MAX_BY(g.fiscal_period, g.period_start) AS fiscal_period_end,
        MAX_BY(g.report_date, g.period_start)   AS latest_report_date,
        MIN(g.period_start)::VARCHAR
            || ' to ' || MAX(g.period_start)::VARCHAR
            || ' (' || COUNT(*) || ' quarters)'  AS date_range
    FROM {{ prefix }}_groups g
    INNER JOIN {{ prefix }}_latest l
      ON {% for col in group_cols %}g.{{ col }} = l.{{ col }}{% if not loop.last %} AND {% endif %}{% endfor %}
    WHERE g.is_accel = 1
    GROUP BY g.{{ group_cols | join(', g.') }}, g.ag, l.latest_period_start
    HAVING COUNT(*) >= {{ min_count }}
       AND MAX(g.period_start) = ANY_VALUE(l.latest_period_start)
),
{% endmacro %}
