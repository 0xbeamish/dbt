{% macro detect_equity_extreme(source_cte, group_cols, prefix, value_col, date_col, direction='high') %}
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
        prefix:      Unique CTE name prefix to avoid collisions (e.g., 'eq_ath').
                     Symmetric with detect_equity_streak / detect_equity_accel.
        value_col:   typically 'period_value'
        date_col:    typically 'period_start'
        direction:   'high' for ATH, 'low' for ATL — selects MAX vs MIN, the
                     comparison operator, and the previous_*_value /
                     percent_*_previous output column names.

    Outputs CTEs (no trailing comma — caller's next clause is a SELECT, not another CTE):
        {prefix}_with_extreme
        {prefix}_with_extreme_date
        {prefix}_results
#}

{% set is_high = direction == 'high' %}
{% set value_label = 'ath' if is_high else 'atl' %}
{% set agg_func = 'MAX' if is_high else 'MIN' %}
{% set compare_op = '>' if is_high else '<' %}
{% set pct_col = 'percent_above_previous' if is_high else 'percent_below_previous' %}
{% set group_cols_str = group_cols | join(', ') %}

{{ prefix }}_with_extreme AS (
    SELECT
        *,
        {{ agg_func }}({{ value_col }}) OVER (
            PARTITION BY {{ group_cols_str }}
            ORDER BY {{ date_col }}
            ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
        ) AS previous_{{ value_label }}_value,
        MAX({{ date_col }}) OVER (
            PARTITION BY {{ group_cols_str }}
        ) AS latest_period_start
    FROM {{ source_cte }}
),

{{ prefix }}_with_extreme_date AS (
    SELECT w.*,
           hist.{{ date_col }} AS previous_{{ value_label }}_date
    FROM {{ prefix }}_with_extreme w
    LEFT JOIN {{ source_cte }} hist
      ON {% for col in group_cols %}w.{{ col }} = hist.{{ col }} AND {% endfor %}
         hist.{{ value_col }} = w.previous_{{ value_label }}_value
      AND hist.{{ date_col }} < w.{{ date_col }}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY {% for col in group_cols %}w.{{ col }}, {% endfor %}w.{{ date_col }}
        ORDER BY hist.{{ date_col }} DESC
    ) = 1
),

{{ prefix }}_results AS (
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
        previous_{{ value_label }}_value,
        previous_{{ value_label }}_date,
        CASE
            WHEN previous_{{ value_label }}_value IS NOT NULL
             AND previous_{{ value_label }}_value > 0
            THEN ROUND((
                {% if is_high %}
                ({{ value_col }} - previous_{{ value_label }}_value)
                {% else %}
                (previous_{{ value_label }}_value - {{ value_col }})
                {% endif %}
                / previous_{{ value_label }}_value) * 100, 2)
            ELSE NULL
        END AS {{ pct_col }}
    FROM {{ prefix }}_with_extreme_date
    WHERE {{ date_col }} = latest_period_start
      AND previous_{{ value_label }}_value IS NOT NULL
      AND {{ value_col }} {{ compare_op }} previous_{{ value_label }}_value
)
{% endmacro %}
