{% macro generate_schema_name(custom_schema_name, node) -%}

    {%- set default_schema = target.schema -%}

    {# 'If there is no custom schema set and we are not in dev, use the default schema' #}
    {%- if custom_schema_name is none and target.name != "dev" -%}

        {{ default_schema }}

    {%- else -%}

        {#
            'If using the dev target, use the dev schema for the user.
            Otherwise, use the default behavior of dbt'
        #}
        {%- if target.name == "dev" -%}

            DEV_{{ env_var('SYSTEM_SNOWFLAKE_USER').split('@')[0] | replace('.', '_') | upper }}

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

    {%- endif -%}

{%- endmacro %}
