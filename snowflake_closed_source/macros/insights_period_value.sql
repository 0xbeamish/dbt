{% macro insights_period_value(metric_type_col, value_col, date_col) -%}
CASE
    WHEN {{ metric_type_col }} IN ('flow', 'weekly_native', 'monthly_native')
        THEN SUM({{ value_col }})
    WHEN {{ metric_type_col }} = 'average'
        THEN AVG({{ value_col }})
    WHEN {{ metric_type_col }} = 'max'
        THEN MAX({{ value_col }})
    WHEN {{ metric_type_col }} = 'min'
        THEN MIN({{ value_col }})
    WHEN {{ metric_type_col }} = 'first'
        THEN MIN_BY({{ value_col }}, {{ date_col }})
    ELSE MAX_BY({{ value_col }}, {{ date_col }})
END
{%- endmacro %}
