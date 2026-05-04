{% macro detect_equity_extreme(source_cte, group_cols, value_col, date_col, direction='high') %}
{#
    Equity-specific ATH/ATL detection.

    Differs from detect_extreme:
    - Quarterly grain only — no daily/weekly/monthly/yearly branching
    - Per-ticker recency gate: fires when this ticker's latest reported quarter
      contains the new extreme. Decoupled from calendar quarter boundaries.
    - No metric_type branching — assumes pre-aggregated quarterly values.

    Args:
        source_cte:  CTE name with columns: domain, entity_id, metric_name,
                     metric_type, unit, period_start, period_end_date,
                     period_value, fiscal_year, fiscal_period, report_date
        group_cols:  identity columns, e.g., ['domain', 'entity_id', 'metric_name']
        value_col:   typically 'period_value'
        date_col:    typically 'period_start'
        direction:   'high' for ATH, 'low' for ATL

    Outputs CTEs (no trailing comma — caller's next clause is a SELECT, not another CTE):
        eq_{prefix}_with_extreme
        eq_{prefix}_with_extreme_date
        eq_{prefix}_results
#}

{% set is_high = direction == 'high' %}
{% set prefix = 'ath' if is_high else 'atl' %}
{% set agg_func = 'MAX' if is_high else 'MIN' %}
{% set compare_op = '>' if is_high else '<' %}
{% set pct_col = 'percent_above_previous' if is_high else 'percent_below_previous' %}
{% set group_cols_str = group_cols | join(', ') %}

eq_{{ prefix }}_with_extreme AS (
    SELECT
        *,
        {{ agg_func }}({{ value_col }}) OVER (
            PARTITION BY {{ group_cols_str }}
            ORDER BY {{ date_col }}
            ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
        ) AS previous_{{ prefix }}_value,
        MAX({{ date_col }}) OVER (
            PARTITION BY {{ group_cols_str }}
        ) AS latest_period_start
    FROM {{ source_cte }}
),

eq_{{ prefix }}_with_extreme_date AS (
    SELECT w.*,
           hist.{{ date_col }} AS previous_{{ prefix }}_date
    FROM eq_{{ prefix }}_with_extreme w
    LEFT JOIN {{ source_cte }} hist
      ON {% for col in group_cols %}w.{{ col }} = hist.{{ col }} AND {% endfor %}
         hist.{{ value_col }} = w.previous_{{ prefix }}_value
      AND hist.{{ date_col }} < w.{{ date_col }}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY {% for col in group_cols %}w.{{ col }}, {% endfor %}w.{{ date_col }}
        ORDER BY hist.{{ date_col }} DESC
    ) = 1
),

eq_{{ prefix }}_results AS (
    SELECT
        {{ group_cols_str }},
        metric_type,
        unit,
        'quarterly' AS horizon,
        {{ value_col }} AS new_value,
        {{ date_col }} AS new_date,
        period_end_date,
        fiscal_year,
        fiscal_period,
        report_date,
        previous_{{ prefix }}_value,
        previous_{{ prefix }}_date,
        CASE
            WHEN previous_{{ prefix }}_value IS NOT NULL
             AND previous_{{ prefix }}_value > 0
            THEN ROUND((
                {% if is_high %}
                ({{ value_col }} - previous_{{ prefix }}_value)
                {% else %}
                (previous_{{ prefix }}_value - {{ value_col }})
                {% endif %}
                / previous_{{ prefix }}_value) * 100, 2)
            ELSE NULL
        END AS {{ pct_col }}
    FROM eq_{{ prefix }}_with_extreme_date
    WHERE {{ date_col }} = latest_period_start
      AND previous_{{ prefix }}_value IS NOT NULL
      AND {{ value_col }} {{ compare_op }} previous_{{ prefix }}_value
)
{% endmacro %}
