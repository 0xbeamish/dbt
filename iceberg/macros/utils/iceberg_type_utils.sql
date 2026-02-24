{#
    Utility macros for converting Snowflake types to Iceberg-compatible types.

    Iceberg has stricter type requirements than Snowflake:
    - TIMESTAMP precision max is 6 (not 9)
    - NUMBER/FIXED need explicit precision or conversion to BIGINT
    - VARIANT is not supported (convert to TEXT)
#}

{% macro get_iceberg_type(snowflake_type) %}
    {#- Convert a Snowflake data type to an Iceberg-compatible type -#}
    {%- set sf_type = snowflake_type | upper -%}

    {%- if 'TIMESTAMP_NTZ' in sf_type -%}
        {{ return('TIMESTAMP_NTZ(6)') }}
    {%- elif 'TIMESTAMP_TZ' in sf_type -%}
        {{ return('TIMESTAMP_TZ(6)') }}
    {%- elif 'TIMESTAMP_LTZ' in sf_type -%}
        {{ return('TIMESTAMP_LTZ(6)') }}
    {%- elif 'NUMBER' in sf_type or sf_type == 'FIXED' -%}
        {# NUMBER(38,0) etc -> BIGINT #}
        {{ return('BIGINT') }}
    {%- elif sf_type == 'VARIANT' -%}
        {{ return('STRING') }}
    {%- elif sf_type == 'FLOAT' -%}
        {{ return('DOUBLE') }}
    {%- elif 'VARCHAR' in sf_type or 'CHARACTER VARYING' in sf_type or sf_type == 'TEXT' or 'STRING' in sf_type -%}
        {# Iceberg only supports max length VARCHAR or STRING #}
        {{ return('STRING') }}
    {%- else -%}
        {{ return(sf_type) }}
    {%- endif -%}
{% endmacro %}


{% macro get_iceberg_cast_expression(column_name, snowflake_type) %}
    {#- Generate a CAST expression for a column to make it Iceberg-compatible -#}
    {%- set sf_type = snowflake_type | upper -%}
    {%- set quoted_col = '"' ~ column_name ~ '"' -%}

    {%- if 'TIMESTAMP_NTZ' in sf_type -%}
        {{ return(quoted_col ~ '::TIMESTAMP_NTZ(6) as ' ~ quoted_col) }}
    {%- elif 'TIMESTAMP_TZ' in sf_type -%}
        {{ return(quoted_col ~ '::TIMESTAMP_TZ(6) as ' ~ quoted_col) }}
    {%- elif 'TIMESTAMP_LTZ' in sf_type -%}
        {{ return(quoted_col ~ '::TIMESTAMP_LTZ(6) as ' ~ quoted_col) }}
    {%- elif sf_type == 'VARIANT' -%}
        {{ return(quoted_col ~ '::TEXT as ' ~ quoted_col) }}
    {%- elif sf_type == 'NUMBER' or sf_type == 'FIXED' -%}
        {{ return(quoted_col ~ '::BIGINT as ' ~ quoted_col) }}
    {%- else -%}
        {{ return(quoted_col) }}
    {%- endif -%}
{% endmacro %}


{% macro build_iceberg_column_definitions(columns) %}
    {#-
        Build column definitions for CREATE ICEBERG TABLE from a list of columns.
        Each column should have 'name' and 'data_type' attributes.
    -#}
    {%- set column_defs = [] -%}
    {%- for column in columns -%}
        {%- set iceberg_type = get_iceberg_type(column.data_type) -%}
        {%- do column_defs.append('"' ~ column.name ~ '" ' ~ iceberg_type) -%}
    {%- endfor -%}
    {{ return(column_defs | join(', ')) }}
{% endmacro %}


{% macro build_iceberg_select_columns(columns) %}
    {#-
        Build SELECT column expressions with appropriate casts for Iceberg compatibility.
        Each column should have 'name' and 'data_type' attributes.
    -#}
    {%- set select_cols = [] -%}
    {%- for column in columns -%}
        {%- set cast_expr = get_iceberg_cast_expression(column.name, column.data_type) -%}
        {%- do select_cols.append(cast_expr) -%}
    {%- endfor -%}
    {{ return(select_cols | join(', ')) }}
{% endmacro %}
