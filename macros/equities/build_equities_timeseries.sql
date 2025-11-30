{% macro build_equities_timeseries(ticker, period) %}

{% set metrics = dbt_utils.get_column_values(
    ref('fact_publiccomps_data'), 'metric',
    where="ticker = '" ~ ticker ~ "' AND period = '" ~ period ~ "'"
) %}

{# Quoted lists for WHERE and PIVOT #}
{% set pivot_values_for_where = [] %}
{% set pivot_values_for_pivot = [] %}
{% for m in metrics %}
    {% do pivot_values_for_where.append('\'' ~ m ~ '\'') %}
    {% do pivot_values_for_pivot.append('\'' ~ m ~ '\'' ~ ' as ' ~ m.upper()) %}
{% endfor %}

{# Define normalized helper lists (lowercase, spaces/dashes -> underscores) #}
{% set no_scale_metrics_normalized = [
    'us_revenue',
    'international_revenue',
    'number_of_employees',
    'rpo_within_the_next_12_months',
    'rpo_after_the_next_12_months',
    'rpo_total',
    'outstanding_shares',
    'outstanding_shares_class_a',
    'outstanding_shares_class_b',
    'weighted_average_ordinary_shares_outstanding_basic',
    'weighted_average_ordinary_shares_outstanding_diluted'
] %}

{# Forward-fill (past-looking) metrics: shares, cash, debt (normalized) #}
{% set backfill_metrics_normalized = [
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

{# Dynamic select list from pivoted table: scale most metrics by 1000 #}
{% set metric_select = [] %}
{% for m in metrics %}
    {% set col = m.upper() %}
    {% set m_norm = m | lower | replace(' ', '_') | replace('-', '_') %}
    {% if m_norm in no_scale_metrics_normalized %}
        {% do metric_select.append('pm.' ~ col ~ ' as ' ~ m) %}
    {% else %}
        {% do metric_select.append('pm.' ~ col ~ ' * 1000 as ' ~ m) %}
    {% endif %}
{% endfor %}

with publiccomps_data as (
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
),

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
        {# Forward-fill all non-share metrics #}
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
            first_value({{ m }}) ignore nulls over (order by date rows between current row and unbounded following) as {{ m }}{% if not loop.last or share_metrics | length > 0 %},{% endif %}
        {% endfor %}
        {# Backfill share-count metrics #}
        {% for m in share_metrics %}
            {% set m_norm = m | lower | replace(' ', '_') | replace('-', '_') %}
            {% if m_norm == 'outstanding_shares' %}
            coalesce(
                last_value({{ m }}) ignore nulls over (order by date rows between unbounded preceding and current row),
                last_value(weighted_average_ordinary_shares_outstanding_diluted) ignore nulls over (order by date rows between unbounded preceding and current row)
            ) as {{ m }}{% if not loop.last %},{% endif %}
            {% else %}
            last_value({{ m }}) ignore nulls over (order by date rows between unbounded preceding and current row) as {{ m }}{% if not loop.last %},{% endif %}
            {% endif %}
        {% endfor %}
    from data_with_gaps
)

select *
from forward_and_backfill_data
order by date desc

{% endmacro %}
