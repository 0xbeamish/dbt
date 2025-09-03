{% macro detect_ez_metrics_nulls(model, consecutive_non_nulls=3, days_back=60) %}

{% set model_ref = ref(model) %}

WITH recent_data AS (
    SELECT *
    FROM {{ model_ref }}
    WHERE date >= (select dateadd('day', -{{ days_back }}, max(date)) from {{ model_ref }})
)

SELECT
    (
    {% set columns = dbt_utils.get_filtered_columns_in_relation(from=model_ref) %}
    {%- for col in columns -%}
        ({{ col }} IS NULL 
        -- not putting this in a loop because I want to evaluate this block as a whole
        AND (
            LAG({{ col }}, 1) OVER (ORDER BY date ASC) IS NOT NULL
            AND LAG({{ col }}, 2) OVER (ORDER BY date ASC) IS NOT NULL
            AND LAG({{ col }}, 3) OVER (ORDER BY date ASC) IS NOT NULL
        )
        )
        {%- if not loop.last %} OR {% endif -%}
    {%- endfor -%}
    ) AS has_null_after_non_null
FROM recent_data
ORDER BY date DESC

{% endmacro %}