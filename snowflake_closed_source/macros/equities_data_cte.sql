{% macro equities_data_cte(name='equities_data') %}
{#
    Emits the standard equities-data CTE that every equity-aware flag model
    needs. Single source of truth for the column projection from
    stg_equities_classified_source_data.

    Args:
        name:  The CTE alias to emit (default: 'equities_data')

    Output: a single CTE named `{{ name }}` with a trailing comma, ready to be
    chained to subsequent CTEs (typically a detect_equity_* macro call).

    Caller pattern:
        {% if var('include_equities', false) %}
        {{ equities_data_cte() }}
        {{ detect_equity_streak('equities_data', ...) }}
        {% endif %}
#}
{{ name }} AS (
    SELECT
        domain, entity_id, metric_name, metric_type, unit,
        period_start, period_end_date, period_value, horizon,
        fiscal_year, fiscal_period, report_date
    FROM {{ ref('stg_equities_classified_source_data') }}
),
{% endmacro %}
