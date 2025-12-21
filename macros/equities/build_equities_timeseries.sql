{% macro build_equities_timeseries(ticker, period, skip_scaling=false, metric_start_dates=none) %}

{% if metric_start_dates is none %}
    {% set metric_start_dates = {} %}
{% endif %}

{% set metrics = dbt_utils.get_column_values(
    ref('fact_publiccomps_data'), 'metric',
    where="ticker = '" ~ ticker ~ "' AND period = '" ~ period ~ "'"
) %}

{# Quoted lists for WHERE and PIVOT #}
{% set pivot_values_for_where = [] %}
{% set pivot_values_for_pivot = [] %}
{% for m in metrics %}
    {% do pivot_values_for_where.append('\'' ~ m ~ '\'') %}
    {# Prefix column names that start with a digit to make them valid SQL identifiers #}
    {% set col_name = m.upper() %}
    {% if col_name[0:1] | int(-1) >= 0 %}
        {% set col_name = 'METRIC_' ~ col_name %}
    {% endif %}
    {% do pivot_values_for_pivot.append('\'' ~ m ~ '\'' ~ ' as ' ~ col_name) %}
{% endfor %}

{# Define normalized helper lists (lowercase, spaces/dashes -> underscores) #}
{% set no_scale_metrics_normalized = [
    'us_revenue',
    'international_revenue',
    'number_of_employees',
    'rpo_within_the_next_12_months',
    'rpo_after_the_next_12_months',
    'rpo_total',
    'total_outstanding_shares',
    'outstanding_shares',
    'outstanding_shares_class_a',
    'outstanding_shares_class_b',
    'weighted_average_ordinary_shares_outstanding_basic',
    'weighted_average_ordinary_shares_outstanding_diluted'
] %}

{# Forward-fill (past-looking) metrics: shares, cash, debt (normalized) #}
{% set backfill_metrics_normalized = [
    'total_outstanding_shares',
    'outstanding_shares',
    'outstanding_shares_class_a',
    'outstanding_shares_class_b',
    'weighted_average_ordinary_shares_outstanding_basic',
    'weighted_average_ordinary_shares_outstanding_diluted',
    'cash_and_cash_equivalents',
    'cash',
    'long_term_debt',
    'short_term_debt',
    'other_debt',
    'total_debt',
    'debt'
] %}

{# Dynamic select list from pivoted table: scale most metrics by 1000 unless skip_scaling is true #}
{# Also build a mapping for final output column names #}
{% set metric_select = [] %}
{% set metric_col_map = {} %}
{% for m in metrics %}
    {% set col = m.upper() %}
    {# Prefix column names that start with a digit #}
    {% if col[0:1] | int(-1) >= 0 %}
        {% set col = 'METRIC_' ~ col %}
    {% endif %}
    {% do metric_col_map.update({m: col}) %}
    {% set m_norm = m | lower | replace(' ', '_') | replace('-', '_') %}
    {% if skip_scaling or m_norm in no_scale_metrics_normalized %}
        {% do metric_select.append('pm.' ~ col ~ ' as ' ~ col) %}
    {% else %}
        {% do metric_select.append('pm.' ~ col ~ ' * 1000 as ' ~ col) %}
    {% endif %}
{% endfor %}

{# Final select list: apply optional start-date cutoffs per metric (by normalized metric name) #}
{% set final_metric_select = [] %}
{% for m in metrics %}
    {% set col = metric_col_map[m] %}
    {% set m_norm = m | lower | replace(' ', '_') | replace('-', '_') %}
    {% set start_date = metric_start_dates.get(m_norm) %}
    {% if start_date %}
        {% do final_metric_select.append("case when date < '" ~ start_date ~ "' then null else " ~ col ~ " end as " ~ col) %}
    {% else %}
        {% do final_metric_select.append(col) %}
    {% endif %}
{% endfor %}

with
    {{ build_equities_timeseries__pivot_ctes(ticker, period, pivot_values_for_where, pivot_values_for_pivot) }}
    , {{ build_equities_timeseries__fill_ctes(metrics, metric_col_map, backfill_metrics_normalized, metric_select) }}

select *
from (
    select
        date,
        period_end_date,
        company_name,
        file_name,
        fiscal_quarter,
        fiscal_year,
        ticker,
        {{ final_metric_select | join(',\n        ') }}
    from forward_and_backfill_data
) forward_and_backfill_data
order by date desc

{% endmacro %}


{% macro build_equities_timeseries__pivot_ctes(ticker, period, pivot_values_for_where, pivot_values_for_pivot) %}
publiccomps_data as (
    select
        period_end,
        company_name,
        file_name,
        fiscal_quarter,
        fiscal_year,
        ticker,
        metric,
        value
    from {{ ref('fact_publiccomps_data') }}
    where ticker = '{{ ticker }}'
      and period = '{{ period }}'
      and metric in ({{ pivot_values_for_where | join(', ') }})
),

pivot_metrics as (
    select *
    from (
        select
            date(period_end) as period_end_date,
            company_name,
            file_name,
            fiscal_quarter,
            fiscal_year,
            ticker,
            metric,
            value
        from publiccomps_data
    )
    pivot (
        max(value)
        for metric in ({{ pivot_values_for_pivot | join(', ') }})
    )
)
{% endmacro %}


{% macro build_equities_timeseries__fill_ctes(metrics, metric_col_map, backfill_metrics_normalized, metric_select) %}
date_spine as (
    select date
    from {{ ref('dim_date_spine') }}
    where date >= (select min(period_end_date) from pivot_metrics)
      and date <= to_date(sysdate())
),

data_with_gaps as (
    select
        ds.date,
        pm.period_end_date,
        pm.company_name,
        pm.file_name,
        pm.fiscal_quarter,
        pm.fiscal_year,
        pm.ticker,
        {{ metric_select | join(',\n        ') }}
    from date_spine ds
    left join pivot_metrics pm on pm.period_end_date = ds.date
),

forward_and_backfill_data as (
    select
        date,
        max(period_end_date) over () as period_end_date,
        first_value(company_name) ignore nulls over (order by date rows between current row and unbounded following) as company_name,
        first_value(file_name) ignore nulls over (order by date rows between current row and unbounded following) as file_name,
        first_value(fiscal_quarter) ignore nulls over (order by date rows between current row and unbounded following) as fiscal_quarter,
        first_value(fiscal_year) ignore nulls over (order by date rows between current row and unbounded following) as fiscal_year,
        first_value(ticker) ignore nulls over (order by date rows between current row and unbounded following) as ticker,
        {% set non_share = [] %}
        {% set share_metrics = [] %}
        {% for m in metrics %}
            {% set m_norm = m | lower | replace(' ', '_') | replace('-', '_') %}
            {% if m_norm in backfill_metrics_normalized %}
                {% do share_metrics.append(m) %}
            {% else %}
                {% do non_share.append(m) %}
            {% endif %}
        {% endfor %}

        {% for m in non_share %}
            {% set col = metric_col_map[m] %}
            first_value({{ col }}) ignore nulls over (order by date rows between current row and unbounded following) as {{ col }}{% if not loop.last or share_metrics | length > 0 %},{% endif %}
        {% endfor %}
        {% for m in share_metrics %}
            {% set col = metric_col_map[m] %}
            {% set m_norm = m | lower | replace(' ', '_') | replace('-', '_') %}
            {% if m_norm == 'outstanding_shares' %}
                {% set diluted_col = none %}
                {% for metric in metrics %}
                    {% set metric_norm = metric | lower | replace(' ', '_') | replace('-', '_') %}
                    {% if metric_norm == 'weighted_average_ordinary_shares_outstanding_diluted' or metric_norm == 'weighted_average_shares_outstanding_diluted' %}
                        {% set diluted_col = metric_col_map[metric] %}
                    {% endif %}
                {% endfor %}
                {% if diluted_col %}
            coalesce(
                last_value({{ col }}) ignore nulls over (order by date rows between unbounded preceding and current row),
                last_value({{ diluted_col }}) ignore nulls over (order by date rows between unbounded preceding and current row)
            ) as {{ col }}{% if not loop.last %},{% endif %}
                {% else %}
            last_value({{ col }}) ignore nulls over (order by date rows between unbounded preceding and current row) as {{ col }}{% if not loop.last %},{% endif %}
                {% endif %}
            {% else %}
            last_value({{ col }}) ignore nulls over (order by date rows between unbounded preceding and current row) as {{ col }}{% if not loop.last %},{% endif %}
            {% endif %}
        {% endfor %}
    from data_with_gaps
)
{% endmacro %}
