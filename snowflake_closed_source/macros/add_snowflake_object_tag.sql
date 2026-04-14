{% macro add_snowflake_object_tag(tag_dict) %}
  {% set database = model.database %}
  {% set schema = model.schema %}
  {% set alias = model.alias %}

    {% set tags_list = [] %}
    {% set tags_string = '' %}
        -- Iterate over tag config in each model and create the tag in the schema if it doesn't exist already
        {% for tag_key, tag_value_string in tag_dict.items() %}
            USE SCHEMA {{ database }}.{{ schema }};
            CREATE TAG IF NOT EXISTS {{ tag_key }};
            -- Tables may have multiple tags, stored as a list of strings
            -- Save each key = 'value' pair for later use
            -- in the ALTER TABLE statement
            {% set tag_value = "'" ~ tag_value_string ~ "'" %}
            {% do tags_list.append(tag_key ~ ' = ' ~ tag_value) %}
        {% endfor %}

        -- Add the tag(s) to the table/iceberg table as appropriate
        {% if model.config.table_format == 'iceberg' %}
            alter iceberg table {{ database }}.{{ schema }}.{{ alias }} set tag {{ tags_list | join(', ') }};
        {% else %}
            alter table {{ database }}.{{ schema }}.{{ alias }} set tag {{ tags_list | join(', ') }};
        {% endif %}
{% endmacro %}
