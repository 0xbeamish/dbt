{#
    Custom incremental materialization for Databricks Unity Catalog Iceberg tables.
    Uses DELETE + INSERT strategy instead of MERGE.

    Problem: Snowflake catalog-linked databases (Unity Catalog) don't support CTAS.
    Solution: Create tmp table in a staging database, then DELETE + INSERT into the Iceberg target.

    Required config:
    - incremental_key: Column used for the delete cutoff (e.g., 'DATE')

    Optional config:
    - staging_database: Where to create tmp tables (default: 'PC_DBT_DB')
    - staging_schema: Schema for tmp tables (default: 'DEV_<USER>')
    - backfill_date: Specific date to use as delete cutoff (overrides default logic)
                     Can also be set via dbt var: --vars '{"backfill_date": "2024-01-01"}'

    Delete strategy (when backfill_date is not set):
    - Sunday: delete last 14 days (self-heal)
    - Other days: delete last 3 days
#}

{% materialization incremental_unity_catalog_delete_insert, adapter='snowflake' %}

    {# -- Setup -- #}
    {% set original_query_tag = set_query_tag() %}

    {# -- Config -- #}
    {% set incremental_key = config.require('incremental_key') %}
    {% set partition_by = config.get('partition_by') %}
    {% set staging_database = config.get('staging_database', 'PC_DBT_DB') %}
    {% set staging_schema = config.get('staging_schema', 'PROD') %}
    {% set full_refresh_mode = should_full_refresh() %}
    {# backfill_date can be set via config or dbt var (var takes precedence) #}
    {% set backfill_date = var('backfill_date', config.get('backfill_date', none)) %}

    {# -- Relations -- #}
    {% set target_relation = this %}

    {# -- Build target relation string with quoted schema and table for Iceberg DDL -- #}
    {# Unity Catalog requires quoted identifiers for case-sensitive schema/table names #}
    {# Remove PROD_ prefix from schema name if present #}
    {% set target_schema = target_relation.schema | replace('PROD_', '') %}
    {% set target_relation_quoted = target_relation.database ~ '."' ~ target_schema ~ '"."' ~ target_relation.identifier ~ '"' %}

    {# -- Check if table exists using SHOW TABLES -- #}
    {# Note: We skip load_relation() because Unity Catalog uses lowercase identifiers #}
    {# which causes dbt's case-insensitive lookup to find an "approximate match" and fail #}
    {%- set ns = namespace(table_exists = false) -%}
    {%- call statement('check_table_exists', fetch_result=True) -%}
        show tables like '{{ target_relation.identifier }}' in {{ target_relation.database }}."{{ target_schema }}"
    {%- endcall -%}
    {%- set check_result = load_result('check_table_exists') -%}
    {%- if check_result and check_result['table'] and check_result['table'].rows | length > 0 -%}
        {%- set ns.table_exists = true -%}
    {%- endif -%}

    {# -- Tmp relation in staging DB (supports CTAS) -- #}
    {% set tmp_identifier = this.identifier ~ '__dbt_tmp_' ~ invocation_id[:8] ~ '_' ~ this.database | lower | replace('artemis_iceberg_unity_catalog_', '') %}
    {% set tmp_relation = api.Relation.create(
        database=staging_database,
        schema=staging_schema,
        identifier=tmp_identifier,
        type='table'
    ) %}

    {{ run_hooks(pre_hooks) }}

    {# -- Step 1: Create tmp table in staging DB using CTAS -- #}
    {% call statement('create_tmp_table') %}
        create or replace table {{ tmp_relation }} as (
            {{ sql }}
        )
    {% endcall %}

    {# -- Step 2: Get column info from tmp table -- #}
    {% set columns = adapter.get_columns_in_relation(tmp_relation) %}

    {# -- Step 3: Handle target table creation/refresh -- #}
    {% if not ns.table_exists %}
        {# Table doesn't exist: CREATE then INSERT #}

        {# Build column definitions with Iceberg-compatible types #}
        {% set column_defs = [] %}
        {% for column in columns %}
            {% set iceberg_type = get_iceberg_type(column.data_type) %}
            {% do column_defs.append('"' ~ column.name ~ '" ' ~ iceberg_type) %}
        {% endfor %}

        {# Create the Iceberg table with explicit DDL #}
        {# Note: For CLD, all parameters (CATALOG/EXTERNAL_VOLUME/etc) are inferred from the database #}
        {% call statement('create_iceberg_table') %}
            create iceberg table {{ target_relation_quoted }} (
                {{ column_defs | join(', ') }}
            )
            {% if partition_by %}
                partition by ({{ partition_by }})
            {% endif %}
        {% endcall %}

        {# Insert all data from tmp #}
        {% set dest_cols_quoted = [] %}
        {% for column in columns %}
            {% do dest_cols_quoted.append('"' ~ column.name ~ '"') %}
        {% endfor %}
        {% set dest_cols_csv = dest_cols_quoted | join(', ') %}

        {% call statement('main') %}
            insert into {{ target_relation_quoted }} ({{ dest_cols_csv }})
            select {{ dest_cols_csv }}
            from {{ tmp_relation }}
        {% endcall %}

    {% elif full_refresh_mode %}
        {# Table exists and full refresh: TRUNCATE then INSERT (preserves Delta Share setup) #}

        {% set dest_cols_quoted = [] %}
        {% for column in columns %}
            {% do dest_cols_quoted.append('"' ~ column.name ~ '"') %}
        {% endfor %}
        {% set dest_cols_csv = dest_cols_quoted | join(', ') %}

        {% call statement('truncate_table') %}
            truncate table {{ target_relation_quoted }}
        {% endcall %}

        {% call statement('main') %}
            insert into {{ target_relation_quoted }} ({{ dest_cols_csv }})
            select {{ dest_cols_csv }}
            from {{ tmp_relation }}
        {% endcall %}

    {% else %}
        {# -- Incremental: DELETE + INSERT strategy -- #}

        {# Use tmp table columns since existing_relation may be none for CLD tables #}
        {% set dest_columns = columns %}
        {% set dest_cols_csv = get_quoted_csv(dest_columns | map(attribute='name')) %}

        {# Delete rows based on cutoff: use backfill_date if provided, otherwise Sunday = 14 days back, other days = 3 days back #}
        {% call statement('delete_old_rows') %}
            delete from {{ target_relation_quoted }}
            where "{{ incremental_key }}" >= (
                {% if backfill_date %}
                    '{{ backfill_date }}'::date
                {% else %}
                    case
                        when dayofweek(sysdate()) = 0
                        then dateadd('day', -14, sysdate())
                        else dateadd('day', -3, sysdate())
                    end
                {% endif %}
            )
        {% endcall %}

        {# Insert new data from tmp table #}
        {% call statement('main') %}
            insert into {{ target_relation_quoted }} ({{ dest_cols_csv }})
            select {{ dest_cols_csv }}
            from {{ tmp_relation }}
        {% endcall %}

    {% endif %}

    {# -- Cleanup: Drop tmp table after INSERT completes -- #}
    {% call statement('cleanup') %}
        drop table if exists {{ tmp_relation }}
    {% endcall %}

    {{ run_hooks(post_hooks) }}

    {% do unset_query_tag(original_query_tag) %}

    {{ return({'relations': [target_relation]}) }}

{% endmaterialization %}
