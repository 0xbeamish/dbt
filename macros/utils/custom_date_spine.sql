{% macro custom_date_spine(ctes_list, column_name=None) %}

    {# Validation: Ensure ctes_list is not empty #}
    {%- if ctes_list | length == 0 -%}
        {{ exceptions.raise_compiler_error("custom_date_spine requires at least one CTE in ctes_list") }}
    {%- endif -%}

    {%- if column_name is not none -%}
        SELECT DISTINCT ds.date, {{ column_name }}
        FROM {{ ref("dim_date_spine") }} ds
        CROSS JOIN (
            SELECT DISTINCT {{ column_name }} FROM (
                {% for cte in ctes_list %}
                    SELECT c.{{ column_name }} FROM {{ cte }} c
                    {% if not loop.last %}UNION ALL{% endif %}
                {% endfor %}
            )
            WHERE {{ column_name }} IS NOT NULL
        )
    {%- else -%}
        SELECT ds.date
        FROM {{ ref("dim_date_spine") }} ds
    {% endif %}
        -- Note: NULL dates are filtered in MIN() calculation to prevent incorrect date range
        -- Throws error if all CTEs return empty or NULL dates
        WHERE ds.date >= (
            SELECT IFF(
                MIN(date) IS NULL,
                CAST('ERROR: All CTEs in custom_date_spine returned empty or NULL dates' AS DATE),
                MIN(date)
            )
            FROM (
                {% for cte in ctes_list %}
                    SELECT MIN(date) as date FROM {{ cte }}
                    {% if not loop.last %}UNION ALL{% endif %}
                {% endfor %}
            )
            WHERE date IS NOT NULL
        )
        AND ds.date < to_date(sysdate())

{% endmacro %}
