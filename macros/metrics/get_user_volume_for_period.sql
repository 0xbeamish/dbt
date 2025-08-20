{% macro get_user_volume_for_period(source_table, date_col, address_col, volume_col, days, dimension_col=None) %}

SELECT 
    {{ address_col }}
    {% if dimension_col %}
        , {{ dimension_col }}
    {% endif %}
    , SUM({{ volume_col }}) AS volume
FROM {{ source_table }}
WHERE {{ date_col }} >= DATEADD('day', -{{ days }}, CURRENT_DATE)
GROUP BY 1 {% if dimension_col %} , 2 {% endif %}

{% endmacro %}