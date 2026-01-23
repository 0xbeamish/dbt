{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "statement_type", "period_end_date"],
        database="SILVER",
        snowflake_warehouse="EQUITIES_S",
        schema="EQUITIES"
    )
}}

with source as (
    select
        unique_id,
        cik,
        ticker,
        spglobal_company_id,
        fiscal_year,
        fiscal_period,
        period_start_date,
        period_end_date,
        report_date,
        original_metric_name as line_item,
        metric_description as line_item_description,
        capiq_data_item_id,
        case when line_item_key = 'effective_tax_rate' then value / 100 else value end as value,
        currency,
        statement_type,
        section_name as source_section,
        presentation_order,
        presentation_order % 10000 as item_order,
        floor(presentation_order / 10000) as section_order,
        is_gaap,
        is_not_meaningful,
        data_source as source_system,
        include_exclude,
        coalesce(display_name, regexp_replace(original_metric_name, '(, Total( - CF)?| - \\(CF\\)| - CF| \\(CF\\))$', '')) as display_name,
        coalesce(line_item_key, lower(regexp_replace(original_metric_name, '[^a-zA-Z0-9]', '_'))) as line_item_key,
        coalesce(section, 'unclassified') as section,
        parent_key,
        coalesce(line_type, 'detail') as line_type,
        coalesce(depth, 2) as depth,
        sort_order
    from {{ ref('fact_equities_financial_metrics') }}
    where statement_type in ('IS', 'BS', 'CF')
      and presentation_order is not null
    {% if is_incremental() %}
      and period_end_date >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

structure as (
    select * from {{ ref('dim_line_items') }}
),

filtered as (
    select * from source
    where coalesce(include_exclude, 'include') != 'exclude'
),

synthetic_subtotals as (
    select
        md5(f.cik || '|' || f.fiscal_year || '|' || f.fiscal_period || '|' || f.statement_type || '|' || f.parent_key || '|synthetic') as unique_id,
        f.cik,
        max(f.ticker) as ticker,
        max(f.spglobal_company_id) as spglobal_company_id,
        f.fiscal_year,
        f.fiscal_period,
        min(f.period_start_date) as period_start_date,
        max(f.period_end_date) as period_end_date,
        max(f.report_date) as report_date,
        coalesce(st.display_name, initcap(replace(f.parent_key, '_', ' '))) as line_item,
        null as line_item_description,
        null as capiq_data_item_id,
        sum(f.value) as value,
        max(f.currency) as currency,
        f.statement_type,
        max(f.source_section) as source_section,
        max(f.presentation_order) + 1 as presentation_order,
        max(f.item_order) + 1 as item_order,
        max(f.section_order) as section_order,
        max(f.is_gaap) as is_gaap,
        false as is_not_meaningful,
        'synthetic' as source_system,
        'include' as include_exclude,
        coalesce(st.display_name, initcap(replace(f.parent_key, '_', ' '))) as display_name,
        f.parent_key as line_item_key,
        coalesce(st.section, max(f.section)) as section,
        st.parent_key as parent_key,
        'subtotal' as line_type,
        coalesce(st.depth, 2) as depth,
        coalesce(st.sort_order, max(f.sort_order) + 1) as sort_order
    from filtered f
    left join structure st
        on f.parent_key = st.line_item_key
        and f.statement_type = st.statement_type
        and st.line_type = 'subtotal'
    where f.parent_key is not null
      and not exists (
          select 1 from filtered ex
          where ex.cik = f.cik
            and ex.fiscal_year = f.fiscal_year
            and ex.fiscal_period = f.fiscal_period
            and ex.statement_type = f.statement_type
            and ex.line_item_key = f.parent_key
            and ex.line_type in ('subtotal', 'calculated', 'grand_total')
      )
    group by f.cik, f.fiscal_year, f.fiscal_period, f.statement_type, f.parent_key,
             st.display_name, st.section, st.parent_key, st.depth, st.sort_order
),

synthetic_fcf as (
    select
        md5(cik || '|' || fiscal_year || '|' || fiscal_period || '|CF|free_cash_flow|synthetic') as unique_id,
        cik,
        max(ticker) as ticker,
        max(spglobal_company_id) as spglobal_company_id,
        fiscal_year,
        fiscal_period,
        min(period_start_date) as period_start_date,
        max(period_end_date) as period_end_date,
        max(report_date) as report_date,
        'Free Cash Flow' as line_item,
        null as line_item_description,
        null as capiq_data_item_id,
        sum(case when line_item_key = 'cash_from_operations' then value else 0 end)
        + sum(case when line_item_key = 'capital_expenditure' then value else 0 end) as value,
        max(currency) as currency,
        'CF' as statement_type,
        'Header' as source_section,
        1005800 as presentation_order,
        5800 as item_order,
        100 as section_order,
        true as is_gaap,
        false as is_not_meaningful,
        'synthetic' as source_system,
        'include' as include_exclude,
        'Free Cash Flow' as display_name,
        'free_cash_flow' as line_item_key,
        'cash_summary' as section,
        null as parent_key,
        'calculated' as line_type,
        1 as depth,
        1300 as sort_order
    from filtered
    where statement_type = 'CF'
      and line_item_key in ('cash_from_operations', 'capital_expenditure')
    group by cik, fiscal_year, fiscal_period
    having sum(case when line_item_key = 'cash_from_operations' then 1 else 0 end) > 0
),

combined as (
    select *, line_item as original_line_item from filtered
    union all
    select *, line_item as original_line_item from synthetic_subtotals
    union all
    select *, line_item as original_line_item from synthetic_fcf
)

select
    unique_id,
    cik,
    ticker,
    spglobal_company_id,
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    report_date,
    line_item_key,
    display_name,
    original_line_item,
    line_item_description,
    capiq_data_item_id,
    statement_type,
    source_section,
    section,
    parent_key,
    line_type,
    depth,
    value,
    currency,
    presentation_order,
    section_order,
    item_order,
    sort_order,
    is_gaap,
    is_not_meaningful,
    source_system,
    current_timestamp() as updated_at
from combined
