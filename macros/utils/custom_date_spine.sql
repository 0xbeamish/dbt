{% macro custom_date_spine(ctes_list, column_name=None) %}

    {%- if column_name is not none -%}
        SELECT distinct ds.date, {{ column_name }}
        FROM {{ ref("dim_date_spine") }} ds
        CROSS JOIN (
            {% for cte in ctes_list %}
                SELECT c.{{ column_name }} FROM {{ cte }} c
                {%- if not loop.last -%}UNION ALL{%- endif -%}
            {% endfor %}
        )
    {%- else -%}
        SELECT ds.date
        FROM {{ ref("dim_date_spine") }} ds
    {% endif %}
        WHERE ds.date >= (select min(date) from 
            (
            {% for cte in ctes_list %}
                SELECT c.date FROM {{ cte }} c
                {% if not loop.last %}UNION ALL{% endif %}
            {%- endfor %}
            )
        )
        and ds.date < to_date(sysdate())

{% endmacro %}