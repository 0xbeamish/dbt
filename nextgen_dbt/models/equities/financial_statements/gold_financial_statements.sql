{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "statement_type", "period_end_date"],
        database="GOLD",
        snowflake_warehouse="EQUITIES_L",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly", "ai_agent_enabled"],
        group="nextgen_equities_weekly"
    )
}}

/*
    Financial Statements with Source Priority Fallback
    Priority: 1. spglobal_capiq 2. visible_alpha

    Unified financial statements combining:
    - Income Statement (IS)
    - Balance Sheet (BS)
    - Cash Flow Statement (CF)

    All statements use standardized line_item_keys and structure.
    Filter by statement_type to get individual statements.
*/

with source_priority as (
    select 'spglobal_capiq' as data_source, 1 as priority union all
    select 'visible_alpha' as data_source, 2 as priority
),

structure as (
    select * from {{ ref('dim_equity_financial_statements') }}
),

primary_source as (
    select
        md5(cik || '|' || fiscal_year || '|' || fiscal_period || '|' || statement_type || '|' || coalesce(metric_key, lower(regexp_replace(original_metric_name, '[^a-zA-Z0-9]', '_')))) as unique_id,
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
        case when metric_key = 'effective_tax_rate' then value / 100 else value end as value,
        currency,
        statement_type,
        section_name as source_section,
        presentation_order,
        coalesce(sort_order, presentation_order % 10000) as item_order,
        floor(presentation_order / 10000) as section_order,
        is_gaap,
        is_not_meaningful,
        data_source as source_system,
        include_exclude,
        coalesce(display_name, regexp_replace(original_metric_name, '(, Total( - CF)?| - \\(CF\\)| - CF| \\(CF\\))$', '')) as display_name,
        coalesce(metric_key, lower(regexp_replace(original_metric_name, '[^a-zA-Z0-9]', '_'))) as line_item_key,
        coalesce(section, 'unclassified') as section,
        parent_key,
        coalesce(line_type, 'detail') as line_type,
        coalesce(depth, 2) as depth,
        sort_order
    from {{ ref('fact_equities_financial_metrics') }}
    where statement_type in ('IS', 'BS', 'CF')
      and presentation_order is not null
    {% if is_incremental() %}
      and (
          period_end_date >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
          or report_date >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
      )
    {% endif %}
),

capiq_periods_by_company as (
    select distinct cik, fiscal_year, fiscal_period
    from {{ ref('fact_equities_financial_metrics') }}
    where data_source = 'spglobal_capiq'
),

fallback_source as (
    select
        md5(f.cik || '|' || f.fiscal_year || '|' || f.fiscal_period || '|' || d.statement_type || '|' || f.metric_key) as unique_id,
        f.cik,
        f.ticker,
        f.spglobal_company_id,
        f.fiscal_year,
        f.fiscal_period,
        f.period_start_date,
        f.period_end_date,
        f.report_date,
        f.original_metric_name as line_item,
        f.metric_description as line_item_description,
        f.capiq_data_item_id,
        case when f.metric_key = 'effective_tax_rate' then f.value / 100 else f.value end as value,
        f.currency,
        d.statement_type,
        f.section_name as source_section,
        coalesce(d.sort_order * 10 + 10000, 999999) as presentation_order,
        coalesce(d.sort_order, 9999) as item_order,
        100 as section_order,
        coalesce(f.is_gaap, false) as is_gaap,
        f.is_not_meaningful,
        f.data_source as source_system,
        f.include_exclude,
        coalesce(f.display_name, d.display_name, regexp_replace(f.original_metric_name, '(, Total( - CF)?| - \\(CF\\)| - CF| \\(CF\\))$', '')) as display_name,
        f.metric_key as line_item_key,
        coalesce(f.section, d.section, 'unclassified') as section,
        coalesce(f.parent_key, d.parent_key) as parent_key,
        coalesce(f.line_type, d.line_type, 'detail') as line_type,
        coalesce(f.depth, d.depth, 2) as depth,
        coalesce(f.sort_order, d.sort_order) as sort_order
    from {{ ref('fact_equities_financial_metrics') }} f
    inner join {{ ref('dim_equity_financial_statements') }} d on f.metric_key = d.line_item_key
    inner join capiq_periods_by_company cp
        on f.cik = cp.cik
        and f.fiscal_year = cp.fiscal_year
        and f.fiscal_period = cp.fiscal_period
    where f.data_source != 'spglobal_capiq'
      and f.metric_key is not null
      and d.statement_type in ('IS', 'BS', 'CF')
    {% if is_incremental() %}
      and (
          f.period_end_date >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
          or f.report_date >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
      )
    {% endif %}
),

all_sources as (
    select * from primary_source
    union all
    select * from fallback_source
),

source_with_priority as (
    select s.*, sp.priority as source_priority
    from all_sources s
    inner join source_priority sp on s.source_system = sp.data_source
),

source as (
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
        line_item,
        line_item_description,
        capiq_data_item_id,
        value,
        currency,
        statement_type,
        source_section,
        presentation_order,
        item_order,
        section_order,
        is_gaap,
        is_not_meaningful,
        source_system,
        include_exclude,
        display_name,
        line_item_key,
        section,
        parent_key,
        line_type,
        depth,
        sort_order
    from source_with_priority
    qualify row_number() over (
        partition by cik, fiscal_year, fiscal_period, line_item_key
        order by source_priority asc, report_date desc nulls last
    ) = 1
),

filtered as (
    select * from source
    where coalesce(include_exclude, 'include') != 'exclude'
),

synthetic_subtotals as (
    select
        md5(f.cik || '|' || f.fiscal_year || '|' || f.fiscal_period || '|' || f.statement_type || '|' || f.parent_key) as unique_id,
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
        md5(cik || '|' || fiscal_year || '|' || fiscal_period || '|CF|free_cash_flow') as unique_id,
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
    md5(cik || '|' || fiscal_year || '|' || fiscal_period || '|' || statement_type || '|' || line_item_key) as unique_id,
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
qualify row_number() over (
    partition by cik, fiscal_year, fiscal_period, statement_type, line_item_key
    order by case when source_system = 'synthetic' then 1 else 0 end asc
) = 1
