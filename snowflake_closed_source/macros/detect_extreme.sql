{% macro detect_extreme(source_cte, group_cols, value_col, date_col, metric_type_col, horizons, direction='high', cmp_date_expr='CURRENT_DATE() - 1') %}
{#
    Detects all-time extreme values (highs or lows) across multiple time horizons.
    Replaces the separate detect_ath and detect_atl macros.

    Args:
        source_cte:     Name of the CTE containing the source data
        group_cols:     List of columns that identify an entity+metric
        value_col:      Column containing the metric value
        date_col:       Column containing the date
        metric_type_col: Column containing 'flow', 'snapshot', 'weekly_native', or 'monthly_native'
        horizons:       List of horizons to compute (e.g., ['daily', 'weekly', 'monthly', 'quarterly', 'yearly'])
        direction:      'high' for ATH, 'low' for ATL
        cmp_date_expr:  SQL expression for the comparison date
#}

{% set is_high = direction == 'high' %}
{% set prefix = 'ath' if is_high else 'atl' %}
{% set agg_func = 'MAX' if is_high else 'MIN' %}
{% set compare_op = '>' if is_high else '<' %}
{% set pct_col = 'percent_above_previous' if is_high else 'percent_below_previous' %}

{% set group_cols_str = group_cols | join(', ') %}
{% set has_periodic = horizons | reject('equalto', 'daily') | list | length > 0 %}
{% set select_cols = group_cols_str ~ ', ' ~ metric_type_col ~ ', unit, period_value, period_start, horizon, day_count, max_date, period_end, expected_count' %}

{{ prefix }}_params AS (
    SELECT
        {{ cmp_date_expr }} as cmp_date,
        DAYOFWEEKISO({{ cmp_date_expr }}) = 7 as is_end_of_week,
        {{ cmp_date_expr }} = LAST_DAY({{ cmp_date_expr }}) as is_end_of_month,
        {{ cmp_date_expr }} = DATEADD('month', 3, DATE_TRUNC('quarter', {{ cmp_date_expr }}))::DATE - 1 as is_end_of_quarter,
        MONTH({{ cmp_date_expr }}) = 12 AND DAY({{ cmp_date_expr }}) = 31 as is_end_of_year
),

{% if has_periodic %}
{# ===== FLOW METRICS: aggregate daily values into periods using GROUPING SETS ===== #}
flow_periods AS (
    SELECT
        {{ group_cols_str }},
        {{ metric_type_col }},
        unit,
        DATE_TRUNC('week', {{ date_col }}) as week_start,
        DATE_TRUNC('month', {{ date_col }}) as month_start,
        DATE_TRUNC('quarter', {{ date_col }}) as quarter_start,
        DATE_TRUNC('year', {{ date_col }}) as year_start,
        SUM({{ value_col }}) as period_value,
        COUNT(*) as day_count,
        MAX({{ date_col }}) as max_date
    FROM {{ source_cte }}
    WHERE {{ metric_type_col }} = 'flow'
    GROUP BY GROUPING SETS (
        {% set gs_entries = [] %}
        {% if 'weekly' in horizons %}{% do gs_entries.append('(' ~ group_cols_str ~ ', ' ~ metric_type_col ~ ', unit, week_start)') %}{% endif %}
        {% if 'monthly' in horizons %}{% do gs_entries.append('(' ~ group_cols_str ~ ', ' ~ metric_type_col ~ ', unit, month_start)') %}{% endif %}
        {% if 'quarterly' in horizons %}{% do gs_entries.append('(' ~ group_cols_str ~ ', ' ~ metric_type_col ~ ', unit, quarter_start)') %}{% endif %}
        {% if 'yearly' in horizons %}{% do gs_entries.append('(' ~ group_cols_str ~ ', ' ~ metric_type_col ~ ', unit, year_start)') %}{% endif %}
        {{ gs_entries | join(',\n        ') }}
    )
),

flow_with_horizon AS (
    SELECT
        {{ group_cols_str }}, {{ metric_type_col }}, unit, period_value, day_count, max_date,
        CASE
            WHEN week_start IS NOT NULL AND month_start IS NULL THEN 'weekly'
            WHEN month_start IS NOT NULL AND quarter_start IS NULL THEN 'monthly'
            WHEN quarter_start IS NOT NULL AND year_start IS NULL THEN 'quarterly'
            WHEN year_start IS NOT NULL THEN 'yearly'
        END as horizon,
        COALESCE(week_start, month_start, quarter_start, year_start) as period_start,
        CASE
            WHEN week_start IS NOT NULL AND month_start IS NULL
                THEN DATEADD('day', 6, week_start)::DATE
            WHEN month_start IS NOT NULL AND quarter_start IS NULL
                THEN LAST_DAY(month_start)
            WHEN quarter_start IS NOT NULL AND year_start IS NULL
                THEN DATEADD('month', 3, quarter_start)::DATE - 1
            WHEN year_start IS NOT NULL
                THEN DATEADD('year', 1, year_start)::DATE - 1
        END as period_end,
        CASE
            WHEN week_start IS NOT NULL AND month_start IS NULL THEN 7
            WHEN month_start IS NOT NULL AND quarter_start IS NULL
                THEN DATEDIFF('day', month_start, DATEADD('month', 1, month_start))
            WHEN quarter_start IS NOT NULL AND year_start IS NULL
                THEN DATEDIFF('day', quarter_start, DATEADD('month', 3, quarter_start))
            WHEN year_start IS NOT NULL
                THEN DATEDIFF('day', year_start, DATEADD('year', 1, year_start))
        END as expected_count
    FROM flow_periods
    WHERE CASE
        WHEN week_start IS NOT NULL AND month_start IS NULL THEN TRUE
        WHEN month_start IS NOT NULL AND quarter_start IS NULL THEN TRUE
        WHEN quarter_start IS NOT NULL AND year_start IS NULL THEN TRUE
        WHEN year_start IS NOT NULL THEN TRUE
        ELSE FALSE
    END
),

{# ===== WEEKLY NATIVE: values are already weekly aggregates ===== #}
weekly_native_periods AS (
    SELECT
        {{ group_cols_str }}, {{ metric_type_col }}, unit,
        {{ value_col }} as period_value,
        {{ date_col }} as period_start,
        'weekly' as horizon,
        1 as day_count,
        {{ date_col }} as max_date,
        1 as expected_count
    FROM {{ source_cte }}
    WHERE {{ metric_type_col }} = 'weekly_native'

    UNION ALL

    SELECT
        {{ group_cols_str }}, {{ metric_type_col }}, ANY_VALUE(unit) as unit,
        SUM({{ value_col }}) as period_value,
        period_start,
        horizon,
        COUNT(*) as day_count,
        MAX({{ date_col }}) as max_date,
        CASE horizon
            WHEN 'M_START' THEN CEIL(DATEDIFF('day', period_start, DATEADD('month', 1, period_start)) / 7.0)
            WHEN 'Q_START' THEN CEIL(DATEDIFF('day', period_start, DATEADD('month', 3, period_start)) / 7.0)
            WHEN 'Y_START' THEN CEIL(DATEDIFF('day', period_start, DATEADD('year', 1, period_start)) / 7.0)
        END as expected_count
    FROM (
        SELECT {{ group_cols_str }}, {{ metric_type_col }}, unit, {{ value_col }}, {{ date_col }},
            DATE_TRUNC('month', {{ date_col }}) as m_start,
            DATE_TRUNC('quarter', {{ date_col }}) as q_start,
            DATE_TRUNC('year', {{ date_col }}) as y_start
        FROM {{ source_cte }}
        WHERE {{ metric_type_col }} = 'weekly_native'
    )
    UNPIVOT (
        period_start FOR horizon IN (m_start, q_start, y_start)
    )
    GROUP BY {{ group_cols_str }}, {{ metric_type_col }}, period_start, horizon
),

weekly_native_labeled AS (
    SELECT {{ group_cols_str }}, {{ metric_type_col }}, unit, period_value, period_start, day_count, max_date, expected_count,
        CASE horizon
            WHEN 'weekly' THEN 'weekly'
            WHEN 'M_START' THEN 'monthly'
            WHEN 'Q_START' THEN 'quarterly'
            WHEN 'Y_START' THEN 'yearly'
            ELSE horizon
        END as horizon,
        CASE horizon
            WHEN 'weekly' THEN DATEADD('day', 6, period_start)::DATE
            WHEN 'M_START' THEN LAST_DAY(period_start)
            WHEN 'Q_START' THEN DATEADD('month', 3, period_start)::DATE - 1
            WHEN 'Y_START' THEN DATEADD('year', 1, period_start)::DATE - 1
            ELSE period_start
        END as period_end
    FROM weekly_native_periods
),

{# ===== MONTHLY NATIVE: values are already monthly aggregates ===== #}
monthly_native_periods AS (
    SELECT
        {{ group_cols_str }}, {{ metric_type_col }}, unit,
        {{ value_col }} as period_value,
        {{ date_col }} as period_start,
        'monthly' as horizon,
        1 as day_count,
        {{ date_col }} as max_date,
        LAST_DAY({{ date_col }}) as period_end,
        1 as expected_count
    FROM {{ source_cte }}
    WHERE {{ metric_type_col }} = 'monthly_native'

    UNION ALL

    SELECT
        {{ group_cols_str }}, {{ metric_type_col }}, ANY_VALUE(unit) as unit,
        SUM({{ value_col }}) as period_value,
        DATE_TRUNC('quarter', {{ date_col }}) as period_start,
        'quarterly' as horizon,
        COUNT(*) as day_count,
        MAX({{ date_col }}) as max_date,
        DATEADD('month', 3, DATE_TRUNC('quarter', {{ date_col }}))::DATE - 1 as period_end,
        3 as expected_count
    FROM {{ source_cte }}
    WHERE {{ metric_type_col }} = 'monthly_native'
    GROUP BY {{ group_cols_str }}, {{ metric_type_col }}, DATE_TRUNC('quarter', {{ date_col }})

    UNION ALL

    SELECT
        {{ group_cols_str }}, {{ metric_type_col }}, ANY_VALUE(unit) as unit,
        SUM({{ value_col }}) as period_value,
        DATE_TRUNC('year', {{ date_col }}) as period_start,
        'yearly' as horizon,
        COUNT(*) as day_count,
        MAX({{ date_col }}) as max_date,
        DATEADD('year', 1, DATE_TRUNC('year', {{ date_col }}))::DATE - 1 as period_end,
        12 as expected_count
    FROM {{ source_cte }}
    WHERE {{ metric_type_col }} = 'monthly_native'
    GROUP BY {{ group_cols_str }}, {{ metric_type_col }}, DATE_TRUNC('year', {{ date_col }})
),
{% endif %}

{% if 'daily' in horizons %}
{# ===== SNAPSHOT METRICS: daily only ===== #}
snapshot_periods AS (
    SELECT
        {{ group_cols_str }}, {{ metric_type_col }}, unit,
        {{ value_col }} as period_value,
        {{ date_col }} as period_start,
        'daily' as horizon,
        1 as day_count,
        {{ date_col }} as max_date,
        {{ date_col }} as period_end,
        1 as expected_count
    FROM {{ source_cte }}
    WHERE {{ metric_type_col }} = 'snapshot'
),

{# ===== FLOW DAILY: individual daily values for flow metrics ===== #}
flow_daily AS (
    SELECT
        {{ group_cols_str }}, {{ metric_type_col }}, unit,
        {{ value_col }} as period_value,
        {{ date_col }} as period_start,
        'daily' as horizon,
        1 as day_count,
        {{ date_col }} as max_date,
        {{ date_col }} as period_end,
        1 as expected_count
    FROM {{ source_cte }}
    WHERE {{ metric_type_col }} = 'flow'
),
{% endif %}

{# ===== COMBINE ALL PERIODS ===== #}
all_periods AS (
    {% if 'daily' in horizons %}
    SELECT {{ select_cols }} FROM snapshot_periods
    UNION ALL
    SELECT {{ select_cols }} FROM flow_daily
    {% endif %}
    {% if has_periodic %}
        {% if 'daily' in horizons %}UNION ALL{% endif %}
    SELECT {{ select_cols }} FROM flow_with_horizon
    UNION ALL
    SELECT {{ select_cols }} FROM weekly_native_labeled
    UNION ALL
    SELECT {{ select_cols }} FROM monthly_native_periods
    {% endif %}
),

{# ===== WINDOW FUNCTION: compute running extreme ===== #}
with_extreme AS (
    SELECT *,
        {{ agg_func }}(period_value) OVER (
            PARTITION BY {{ group_cols_str }}, {{ metric_type_col }}, horizon
            ORDER BY period_start
            ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
        ) as previous_{{ prefix }}_value
    FROM all_periods
    WHERE period_end < (SELECT cmp_date FROM {{ prefix }}_params)
       OR (horizon = 'daily' AND period_start = (SELECT cmp_date FROM {{ prefix }}_params))
       OR (horizon = 'weekly' AND period_start = DATE_TRUNC('week', (SELECT cmp_date FROM {{ prefix }}_params)))
       OR (horizon = 'monthly' AND period_start = DATE_TRUNC('month', (SELECT cmp_date FROM {{ prefix }}_params)))
       OR (horizon = 'quarterly' AND period_start = DATE_TRUNC('quarter', (SELECT cmp_date FROM {{ prefix }}_params)))
       OR (horizon = 'yearly' AND period_start = DATE_TRUNC('year', (SELECT cmp_date FROM {{ prefix }}_params)))
),

{# ===== Resolve extreme date ===== #}
with_extreme_date AS (
    SELECT w.*,
        hist.period_start as previous_{{ prefix }}_date
    FROM with_extreme w
    LEFT JOIN all_periods hist
      ON {% for col in group_cols %}w.{{ col }} = hist.{{ col }} AND {% endfor %}
         w.{{ metric_type_col }} = hist.{{ metric_type_col }}
      AND w.horizon = hist.horizon
      AND hist.period_value = w.previous_{{ prefix }}_value
      AND hist.period_start < w.period_start
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY {% for col in group_cols %}w.{{ col }}, {% endfor %}w.horizon, w.period_start
        ORDER BY hist.period_start DESC
    ) = 1
),

{# ===== Final results ===== #}
{{ prefix }}_results AS (
    SELECT
        {{ group_cols_str }},
        {{ metric_type_col }} as metric_type,
        unit,
        horizon,
        period_value as new_value,
        period_start as new_date,
        previous_{{ prefix }}_value,
        previous_{{ prefix }}_date,
        CASE WHEN previous_{{ prefix }}_value > 0
             THEN ROUND((
                 {% if is_high %}
                 (period_value - previous_{{ prefix }}_value)
                 {% else %}
                 (previous_{{ prefix }}_value - period_value)
                 {% endif %}
                 / previous_{{ prefix }}_value) * 100, 2)
             ELSE NULL END as {{ pct_col }},
        CASE
            WHEN horizon = 'daily' THEN TRUE
            ELSE max_date >= (SELECT cmp_date FROM {{ prefix }}_params)
        END as is_complete,
        CASE
            WHEN horizon = 'daily' THEN FALSE
            WHEN {{ metric_type_col }} IN ('weekly_native', 'monthly_native') AND horizon IN ('weekly', 'monthly') THEN FALSE
            ELSE day_count = expected_count - 1 AND max_date < (SELECT cmp_date FROM {{ prefix }}_params)
        END as missing_only_last_day
    FROM with_extreme_date
    WHERE (
           (horizon = 'daily' AND period_start = (SELECT cmp_date FROM {{ prefix }}_params))
        OR (horizon = 'weekly' AND period_start = DATE_TRUNC('week', (SELECT cmp_date FROM {{ prefix }}_params)))
        OR (horizon = 'monthly' AND period_start = DATE_TRUNC('month', (SELECT cmp_date FROM {{ prefix }}_params)))
        OR (horizon = 'quarterly' AND period_start = DATE_TRUNC('quarter', (SELECT cmp_date FROM {{ prefix }}_params)))
        OR (horizon = 'yearly' AND period_start = DATE_TRUNC('year', (SELECT cmp_date FROM {{ prefix }}_params)))
      )
      AND previous_{{ prefix }}_value IS NOT NULL
      AND period_value {{ compare_op }} previous_{{ prefix }}_value
      AND (
          horizon = 'daily'
          OR (horizon = 'weekly' AND (SELECT is_end_of_week FROM {{ prefix }}_params))
          OR (horizon = 'monthly' AND (SELECT is_end_of_month FROM {{ prefix }}_params))
          OR (horizon = 'quarterly' AND (SELECT is_end_of_quarter FROM {{ prefix }}_params))
          OR (horizon = 'yearly' AND (SELECT is_end_of_year FROM {{ prefix }}_params))
      )
)
{% endmacro %}
