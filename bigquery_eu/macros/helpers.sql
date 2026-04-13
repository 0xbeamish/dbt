{% macro get_max_timestamp(table_name, timestamp_column) %}
    {% if is_incremental() %}
        {%- set max_timestamp_query -%}
        SELECT MAX({{ timestamp_column }}) as max_timestamp
        FROM {{ table_name }}
        {%- endset -%}

        {%- set max_timestamp_results = run_query(max_timestamp_query) -%}

        {%- if execute -%}
            {% set max_timestamp = max_timestamp_results.columns[0].values()[0] %}
        {% else %} {% set max_timestamp = none %}
        {%- endif -%}

        {{ return(max_timestamp) }}
    {% else %} {{ return(none) }}
    {% endif %}
{% endmacro %}

{% macro export_iceberg_metadata() %}
    EXPORT TABLE METADATA FROM {{ this }}
{% endmacro %}
