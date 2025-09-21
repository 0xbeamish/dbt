{% macro ez_metrics_incremental(date_column, backfill_date=None, custom_healing_days=None) %}
    {% if is_incremental() %}
        {% if backfill_date %}
            and DATE({{ date_column }}) >= DATE('{{ backfill_date }}')
        {% elif custom_healing_days %}
            and {{ date_column }} > (select dateadd(day, -{{ custom_healing_days }}, max(this.date)) from {{ this }} as this)
        {% else %}
            and {{ date_column }} > (select dateadd(day, -2, max(this.date)) from {{ this }} as this)
        {% endif %}
    {% endif %}
{% endmacro %}