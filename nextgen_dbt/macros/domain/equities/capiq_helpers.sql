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
{%- set fy_end = "date_from_parts(" ~ year_expr ~ ", coalesce(" ~ fy_end_month ~ ", 12), 1)" -%}
date(case
    when {{ period_col }} like 'FY-%' or {{ period_col }} like '1Q%' then
        last_day({{ fy_end }} - interval '12 months') + interval '1 day'
    when {{ period_col }} like '2Q%' then
        last_day({{ fy_end }} - interval '9 months') + interval '1 day'
    when {{ period_col }} like '3Q%' then
        last_day({{ fy_end }} - interval '6 months') + interval '1 day'
    when {{ period_col }} like '4Q%' then
        last_day({{ fy_end }} - interval '3 months') + interval '1 day'
    else date_from_parts({{ year_expr }}, 1, 1)
end)
{% endmacro %}


{% macro calc_va_period_end(period_col, fy_end_month) %}
{%- set year_expr = "try_cast(regexp_substr(" ~ period_col ~ ", '\\\\d{4}') as integer)" -%}
date(case
    when {{ period_col }} like 'FY-%' or {{ period_col }} like '4Q%' then
        last_day(date_from_parts({{ year_expr }}, coalesce({{ fy_end_month }}, 12), 1))
    when {{ period_col }} like '1Q%' then
        last_day(date_from_parts({{ year_expr }}, coalesce({{ fy_end_month }}, 12), 1) - interval '9 months')
    when {{ period_col }} like '2Q%' then
        last_day(date_from_parts({{ year_expr }}, coalesce({{ fy_end_month }}, 12), 1) - interval '6 months')
    when {{ period_col }} like '3Q%' then
        last_day(date_from_parts({{ year_expr }}, coalesce({{ fy_end_month }}, 12), 1) - interval '3 months')
    else last_day(date_from_parts({{ year_expr }}, 12, 1))
end)
{% endmacro %}


{% macro to_snake_case(col) %}
{#
    SQL equivalent of the Python _to_snake_case() normalization used in the
    Modal metric standardization pipeline. Produces a consistent snake_case key
    for joining human-readable metric names across sources.

    Steps (mirrors Python logic):
    1. Strip leading/trailing whitespace
    2. Remove footnote markers like " (1)", " (A)"
    3. Strip everything after " - " / " – " / " — "
    4. Replace "%" with "pct"
    5. Lowercase
    6. Replace any run of non-alphanumeric chars with "_"
    7. Collapse multiple underscores, strip leading/trailing underscores

    Usage:
        {{ to_snake_case('t.label') }} = {{ to_snake_case('original_metric_name') }}
#}
trim(
    regexp_replace(
        regexp_replace(
            regexp_replace(
                replace(
                    lower(trim(
                        regexp_replace(
                            regexp_replace({{ col }}, '\\s*\\([A-Za-z0-9]\\)', ''),
                            '\\s+[-–—]\\s+.*$', ''
                        )
                    )),
                    '%', 'pct'
                ),
                '[^a-z0-9]+', '_'
            ),
            '_+', '_'
        ),
        '^_+|_+$', ''
    ),
    '_'
)
{% endmacro %}


{% macro normalize_concept_name(col) %}
{#
    Normalize a financial metric name for fuzzy dedup between EDGAR and IR extract.
    Steps:
    1. Remove parenthetical qualifiers: "(Loss)", "(Gain)", etc.
    2. Replace hyphens/slashes with spaces: "Long-Term" → "Long Term"
    3. Lowercase
    4. Remove noise words that don't change semantic meaning
    5. Collapse whitespace and trim
    Examples:
    - "Repayments of Long-Term Debt" → "repayments long term debt"
    - "Repayments of term debt"      → "repayments term debt"
    - "Total Revenue"                → "revenue"
    - "Net Income (Loss)"           → "net income"
    - "Long-Term Debt"              → "long term debt"
    - "Short-Term Debt"             → "short term debt"
#}
trim(regexp_replace(
    regexp_replace(
        lower(
            regexp_replace(
                regexp_replace({{ col }}, '\\([^)]*\\)', ''),
                '[-/]', ' ')
        ),
        '\\b(total|and|of|the|other)\\b', ''),
    '\\s+', ' '))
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
