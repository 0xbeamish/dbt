{% macro get_user_volume_for_period(source_table, date_col, address_col, volume_col, days, dimension_columns=[]) %}

SELECT 
    {{ address_col }}
    {% for dimension_col in dimension_columns %}
        , {{ dimension_col }}
    {% endfor %}
    , SUM({{ volume_col }}) AS volume
FROM {{ source_table }}
WHERE {{ date_col }} >= DATEADD('day', -{{ days }}, CURRENT_DATE)
GROUP BY 1 {% for dimension_col in dimension_columns %} , {{ loop.index + 1 }} {% endfor %}

{% endmacro %}