{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is not none -%}
        {{ custom_schema_name | trim }}
    {%- elif node.resource_type == 'snapshot' -%}
        {{ target.schema }}_SNAPSHOTS
    {%- else -%}
        {{ target.schema }}
    {%- endif -%}
{%- endmacro %}

