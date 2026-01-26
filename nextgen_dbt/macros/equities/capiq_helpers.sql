{% macro parse_va_fiscal_period(period_col, periodtype_col) %}
case
    when {{ period_col }} like 'FY-%' then 'FY'
    when {{ period_col }} like '1QFY-%' or {{ period_col }} like '1QCY-%' then 'Q1'
    when {{ period_col }} like '2QFY-%' or {{ period_col }} like '2QCY-%' then 'Q2'
    when {{ period_col }} like '3QFY-%' or {{ period_col }} like '3QCY-%' then 'Q3'
    when {{ period_col }} like '4QFY-%' or {{ period_col }} like '4QCY-%' then 'Q4'
    when {{ period_col }} like '1HFY-%' or {{ period_col }} like '1HCY-%' then 'H1'
    when {{ period_col }} like '2HFY-%' or {{ period_col }} like '2HCY-%' then 'H2'
    when {{ period_col }} like 'CY-%' then 'CY'
    else {{ periodtype_col }}
end
{% endmacro %}


{% macro parse_capiq_fiscal_period(period_abbrev, fiscal_quarter) %}
case
    when {{ period_abbrev }} = 'Q' then 'Q' || cast({{ fiscal_quarter }} as varchar)
    when {{ period_abbrev }} in ('A', 'K') then 'FY'
    when {{ period_abbrev }} = 'YTD' then 'YTD'
    when {{ period_abbrev }} = 'LTM' then 'LTM'
    when {{ period_abbrev }} = 'SA' then 'H' || cast({{ fiscal_quarter }} / 2 as varchar)
    else {{ period_abbrev }}
end
{% endmacro %}


{% macro calc_capiq_period_start(period_abbrev, period_end_date) %}
date(case
    when {{ period_abbrev }} = 'A' then dateadd(year, -1, {{ period_end_date }}) + interval '1 day'
    when {{ period_abbrev }} = 'Q' then dateadd(month, -3, {{ period_end_date }}) + interval '1 day'
    when {{ period_abbrev }} = 'SA' then dateadd(month, -6, {{ period_end_date }}) + interval '1 day'
    when {{ period_abbrev }} = 'YTD' then date_trunc('year', {{ period_end_date }})
    when {{ period_abbrev }} = 'LTM' then dateadd(year, -1, {{ period_end_date }}) + interval '1 day'
    else dateadd(year, -1, {{ period_end_date }}) + interval '1 day'
end)
{% endmacro %}


{% macro extract_va_year(period_col) %}
try_cast(regexp_substr({{ period_col }}, '\\d{4}') as integer)
{% endmacro %}


{% macro calc_va_period_start(period_col, fy_end_month) %}
{%- set year_expr = "try_cast(regexp_substr(" ~ period_col ~ ", '\\\\d{4}') as integer)" -%}
date(case
    when {{ period_col }} like 'FY-%' or {{ period_col }} like '%Q1%' then
        date_from_parts({{ year_expr }}, coalesce({{ fy_end_month }}, 12), 1) - interval '1 year' + interval '1 day'
    when {{ period_col }} like '%Q2%' then
        date_from_parts({{ year_expr }}, coalesce({{ fy_end_month }}, 12), 1) - interval '9 months' + interval '1 day'
    when {{ period_col }} like '%Q3%' then
        date_from_parts({{ year_expr }}, coalesce({{ fy_end_month }}, 12), 1) - interval '6 months' + interval '1 day'
    when {{ period_col }} like '%Q4%' then
        date_from_parts({{ year_expr }}, coalesce({{ fy_end_month }}, 12), 1) - interval '3 months' + interval '1 day'
    else date_from_parts({{ year_expr }}, 1, 1)
end)
{% endmacro %}


{% macro calc_va_period_end(period_col, fy_end_month) %}
{%- set year_expr = "try_cast(regexp_substr(" ~ period_col ~ ", '\\\\d{4}') as integer)" -%}
date(case
    when {{ period_col }} like 'FY-%' or {{ period_col }} like '%Q4%' then
        last_day(date_from_parts({{ year_expr }}, coalesce({{ fy_end_month }}, 12), 1))
    when {{ period_col }} like '%Q1%' then
        last_day(date_from_parts({{ year_expr }}, coalesce({{ fy_end_month }}, 12), 1) - interval '9 months')
    when {{ period_col }} like '%Q2%' then
        last_day(date_from_parts({{ year_expr }}, coalesce({{ fy_end_month }}, 12), 1) - interval '6 months')
    when {{ period_col }} like '%Q3%' then
        last_day(date_from_parts({{ year_expr }}, coalesce({{ fy_end_month }}, 12), 1) - interval '3 months')
    else last_day(date_from_parts({{ year_expr }}, 12, 1))
end)
{% endmacro %}


{% macro derive_statement_type(metric_name_col, default_type='OTHER') %}
case
    when lower({{ metric_name_col }}) like '%revenue%' then 'IS'
    when lower({{ metric_name_col }}) like '%income%' then 'IS'
    when lower({{ metric_name_col }}) like '%ebitda%' then 'IS'
    when lower({{ metric_name_col }}) like '%eps%' then 'IS'
    when lower({{ metric_name_col }}) like '%operating%' then 'IS'
    when lower({{ metric_name_col }}) like '%margin%' then 'IS'
    when lower({{ metric_name_col }}) like '%asset%' then 'BS'
    when lower({{ metric_name_col }}) like '%liability%' then 'BS'
    when lower({{ metric_name_col }}) like '%equity%' then 'BS'
    when lower({{ metric_name_col }}) like '%debt%' then 'BS'
    when lower({{ metric_name_col }}) like '%cash flow%' then 'CF'
    when lower({{ metric_name_col }}) like '%capex%' then 'CF'
    when lower({{ metric_name_col }}) like '%free cash%' then 'CF'
    else '{{ default_type }}'
end
{% endmacro %}


{% macro derive_segment_statement_type(dataitem_name_col) %}
case
    when {{ dataitem_name_col }} like '%Revenue%' then 'IS'
    when {{ dataitem_name_col }} like '%Operating Income%' then 'IS'
    when {{ dataitem_name_col }} like '%Net Income%' then 'IS'
    when {{ dataitem_name_col }} like '%Gross Profit%' then 'IS'
    when {{ dataitem_name_col }} like '%EBT%' then 'IS'
    when {{ dataitem_name_col }} like '%Assets%' then 'BS'
    when {{ dataitem_name_col }} like '%CAPEX%' then 'CF'
    when {{ dataitem_name_col }} like '%D&A%' then 'CF'
    else 'SEGMENT'
end
{% endmacro %}
