{% macro latest_developer_data_date() -%}
    -- Get the date of the most recent Sunday and then subtract 14 days
    DATEADD('day', 
        -14 - ((DAYOFWEEKISO(to_date(sysdate())) % 7)), 
        to_date(sysdate())
    )
{%- endmacro %}
