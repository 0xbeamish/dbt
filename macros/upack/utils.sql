{% macro to_address(v) %} lower({{ v }}::string) {% endmacro %}

{% macro to_json(v) %} parse_json({{ v }}::string) {% endmacro %}

{% macro to_number(v) %} {{ v }}::number {% endmacro %}

{% macro to_float(v) %} {{ v }}::float {% endmacro %}

{% macro to_string(v) %} {{ v }}::string {% endmacro %}

{% macro to_timestamp(v) %} {{ v }}::timestamp {% endmacro %}

{% macro to_date(v) %} {{ v }}::date {% endmacro %}

{% macro daily_pct_change(v, date_col='date') %}
    {{ v }} / nullif(lag({{ v }}) OVER (ORDER BY {{ date_col }}), 0) - 1
{% endmacro %}
