{% macro refresh_iceberg_table(iceberg_table_name) %}
    ALTER STAGE artemis_bigquery_us_iceberg_stage REFRESH
{% endmacro %}

{% macro create_iceberg_table(iceberg_table_name) %}
    CALL {{ this.database }}.{{ this.schema }}.create_iceberg_table_sp('{{ iceberg_table_name }}', '{{ this.database }}', '{{ this.schema }}')
{% endmacro %}

{% macro refresh_iceberg_table_execute(iceberg_table_name) %}
    CALL {{ this.database }}.{{ this.schema }}.refresh_iceberg_table_sp('{{ iceberg_table_name }}', '{{ this.database }}', '{{ this.schema }}')
{% endmacro %}
