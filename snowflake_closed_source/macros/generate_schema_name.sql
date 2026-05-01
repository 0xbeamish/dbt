{% macro generate_schema_name(custom_schema_name, node) -%}

    {%- set default_schema = target.schema -%}
    {%- if custom_schema_name is none -%}

        {{ default_schema }}

    {%- else -%}

        {#
            'If the custom schema name is EZ_METRICS, use it as is.
            Otherwise, use the default schema with the custom schema name appended'
        #}
        {%- if custom_schema_name | upper == 'EZ_METRICS' or custom_schema_name | upper == 'EZ_METRICS_BY_DIMENSION' or custom_schema_name | upper == 'EZ_METRICS_RAW' %}
                {{ custom_schema_name | trim }}
            {%- else -%}
                {{ default_schema }}_{{ custom_schema_name | trim }}
        {%- endif -%}

    {%- endif -%}

{%- endmacro %}
