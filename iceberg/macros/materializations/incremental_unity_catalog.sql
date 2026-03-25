{#
    Custom incremental materialization for Databricks Unity Catalog Iceberg tables.

    Problem: Snowflake catalog-linked databases (Unity Catalog) don't support CTAS.
    Solution: Create tmp table in a staging database, then MERGE into the Iceberg target.

    Required config:
    - unique_key: Column(s) for merge deduplication

    Optional config:
    - staging_database: Where to create tmp tables (default: 'PC_DBT_DB')
    - staging_schema: Schema for tmp tables (default: 'DEV_<USER>')
#}

{% materialization incremental_unity_catalog, adapter='snowflake' %}

    {# -- Setup -- #}
    {% set original_query_tag = set_query_tag() %}

    {# -- Config -- #}
    {% set unique_key = config.get('unique_key') %}
    {% set partition_by = config.get('partition_by') %}
    {% set staging_database = config.get('staging_database', 'PC_DBT_DB') %}
    {% set staging_schema = config.get('staging_schema', 'PROD') %}
    {% set full_refresh_mode = should_full_refresh() %}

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
        {# -- Incremental: MERGE from tmp to target -- #}

        {# Use tmp table columns since existing_relation may be none for CLD tables #}
        {% set dest_columns = columns %}
        {% set dest_cols_csv = get_quoted_csv(dest_columns | map(attribute='name')) %}

        {% if unique_key is none %}
            {# No unique key: just append #}
            {% call statement('main') %}
                insert into {{ target_relation_quoted }} ({{ dest_cols_csv }})
                select {{ dest_cols_csv }}
                from {{ tmp_relation }}
            {% endcall %}

        {% else %}
            {# Merge on unique key #}
            {% set unique_key_list = [unique_key] if unique_key is string else unique_key %}
            {% set merge_condition = [] %}
            {% for key in unique_key_list %}
                {% do merge_condition.append('DBT_INTERNAL_DEST."' ~ key ~ '" = DBT_INTERNAL_SOURCE."' ~ key ~ '"') %}
            {% endfor %}

            {% set update_columns = [] %}
            {% for column in dest_columns %}
                {% if column.name not in unique_key_list %}
                    {% do update_columns.append('"' ~ column.name ~ '" = DBT_INTERNAL_SOURCE."' ~ column.name ~ '"') %}
                {% endif %}
            {% endfor %}

            {% set insert_cols = [] %}
            {% set insert_vals = [] %}
            {% for column in dest_columns %}
                {% do insert_cols.append('"' ~ column.name ~ '"') %}
                {% do insert_vals.append('DBT_INTERNAL_SOURCE."' ~ column.name ~ '"') %}
            {% endfor %}

            {% call statement('main') %}
                merge into {{ target_relation_quoted }} as DBT_INTERNAL_DEST
                using {{ tmp_relation }} as DBT_INTERNAL_SOURCE
                on {{ merge_condition | join(' and ') }}
                when matched then update set
                    {{ update_columns | join(', ') }}
                when not matched then insert
                    ({{ insert_cols | join(', ') }})
                    values ({{ insert_vals | join(', ') }})
            {% endcall %}

        {% endif %}

    {% endif %}

    {# -- Cleanup: Drop tmp table after INSERT/MERGE completes -- #}
    {% call statement('cleanup') %}
        drop table if exists {{ tmp_relation }}
    {% endcall %}

    {{ run_hooks(post_hooks) }}

    {% do unset_query_tag(original_query_tag) %}

    {{ return({'relations': [target_relation]}) }}

{% endmaterialization %}
