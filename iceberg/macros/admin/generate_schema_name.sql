{% macro generate_schema_name(custom_schema_name, node) -%}

    {%- set default_schema = target.schema -%}

    {# For Unity Catalog databases, use custom_schema_name directly #}
    {%- if node.database is defined and 'UNITY_CATALOG' in node.database | upper -%}

        {{ custom_schema_name | trim if custom_schema_name else default_schema }}

    {%- else -%}

        {# Standard dbt behavior for non-Unity Catalog databases #}
        {%- if custom_schema_name is none -%}

            {{ default_schema }}

        {%- else -%}

            {{ default_schema }}_{{ custom_schema_name | trim }}

        {%- endif -%}

    {%- endif -%}

{%- endmacro %}
