{#
    Override dbt-snowflake's show_objects_sql for catalog-linked databases.

    Snowflake catalog-linked databases (Unity Catalog) require lowercase
    or double-quoted identifiers. The default macro sends unquoted
    identifiers which Snowflake normalizes to UPPERCASE, causing SQL
    compilation errors (004510).

    Affected databases (kind=CATALOG-LINKED DATABASE):
      - ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1
      - ARTEMIS_ICEBERG_UNITY_CATALOG_EU_WEST_1
      - ARTEMIS_ICEBERG_UNITY_CATALOG_US_EAST_1
      - ARTEMIS_ICEBERG_UNITY_CATALOG_US_WEST_2
#}
{% macro snowflake__show_objects_sql(schema, max_results_per_iter=10000, watermark=none) %}

{%- set schema_str = schema if schema is string else schema | string -%}

{%- if 'UNITY_CATALOG' in schema_str | upper -%}
  {%- set parts = schema_str.replace('"', '').split('.') -%}
  {%- if parts | length == 2 -%}
    {%- set quoted_schema = parts[0] ~ '."' ~ parts[1] | lower ~ '"' -%}
  {%- else -%}
    {%- set quoted_schema = schema_str -%}
  {%- endif -%}

  {%- set _sql -%}
    show objects in {{ quoted_schema }}
      limit {{ max_results_per_iter }}
      {% if watermark is not none -%} from '{{ watermark }}' {%- endif %}
    ;
  {%- endset -%}
{%- else -%}
  {%- set _sql -%}
    show objects in {{ schema }}
      limit {{ max_results_per_iter }}
      {% if watermark is not none -%} from '{{ watermark }}' {%- endif %}
    ;
  {%- endset -%}
{%- endif -%}

{%- do return(_sql) -%}

{% endmacro %}
