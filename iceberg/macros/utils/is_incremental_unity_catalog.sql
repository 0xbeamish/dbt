{#
    Custom is_incremental check for Unity Catalog materializations.

    Use this instead of is_incremental() for models using:
    - incremental_unity_catalog
    - incremental_unity_catalog_delete_insert

    These custom materializations target CLD tables where load_relation()
    may not detect the table, so we check via SHOW TABLES instead.
#}

{% macro is_incremental_unity_catalog() %}
    {%- set materialized = config.get('materialized') -%}

    {# Only applies to our custom materializations #}
    {% if materialized not in ['incremental_unity_catalog', 'incremental_unity_catalog_delete_insert'] %}
        {{ return(false) }}
    {% endif %}

    {% if should_full_refresh() %}
        {{ return(false) }}
    {% endif %}

    {# Check if table exists via SHOW TABLES (load_relation may not detect CLD tables) #}
    {%- set target_schema = this.schema | replace('PROD_', '') -%}
    {%- set check_query -%}
        show tables like '{{ this.identifier }}' in {{ this.database }}."{{ target_schema }}"
    {%- endset -%}
    {%- set check_result = run_query(check_query) -%}

    {{ return(check_result is not none and check_result.rows | length > 0) }}
{% endmacro %}
