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

-- Vendor mapping: CapIQ presentation_order → standardized line_item_key
with vendor_mapping as (
    select 'capiq' as mapping_source, 'IS' as statement_type, range_start, range_end,
           line_item_key as mapped_line_item_key, action, display_name_override,
           section as mapping_section, parent_key as mapping_parent_key
    from {{ ref('capiq_income_statement_mapping_seed') }}
    union all
    select 'capiq', 'BS', range_start, range_end, line_item_key, action, display_name_override, section, parent_key
    from {{ ref('capiq_balance_sheet_mapping_seed') }}
    union all
    select 'capiq', 'CF', range_start, range_end, line_item_key, action, display_name_override, section, parent_key
    from {{ ref('capiq_cash_flow_mapping_seed') }}
),

-- Vendor-agnostic structure definitions
structure as (
    select line_item_key, 'IS' as statement_type, section, parent_key, line_type, display_name, depth, sort_order
    from {{ ref('income_statement_structure_seed') }}
    union all
    select line_item_key, 'BS', section, parent_key, line_type, display_name, depth, sort_order
    from {{ ref('balance_sheet_structure_seed') }}
    union all
    select line_item_key, 'CF', section, parent_key, line_type, display_name, depth, sort_order
    from {{ ref('cash_flow_statement_structure_seed') }}
),

-- Get financial metrics from standardized fact layer
source_metrics as (
    select
        fm.unique_id,
        fm.cik,
        fm.ticker,
        fm.spglobal_company_id,
        fm.fiscal_year,
        fm.fiscal_period,
        fm.period_start_date,
        fm.period_end_date,
        fm.report_date,
        fm.original_metric_name as line_item,
        fm.metric_description as line_item_description,
        fm.capiq_data_item_id,
        fm.value,
        fm.currency,
        fm.statement_type,
        fm.section_name as source_section,
        fm.presentation_order,
        fm.presentation_order % 10000 as item_order,
        floor(fm.presentation_order / 10000) as section_order,
        fm.is_gaap,
        fm.is_not_meaningful,
        fm.data_source as source_system,
        case when fm.data_source = 'spglobal_capiq' then 'capiq' else fm.data_source end as mapping_source
    from {{ ref('fact_equities_financial_metrics') }} fm
    where fm.statement_type in ('IS', 'BS', 'CF')
      and fm.presentation_order is not null
    {% if is_incremental() %}
      and fm.period_end_date >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

-- Classify line items using mapping and structure seeds
classified as (
    select
        sm.unique_id,
        sm.cik,
        sm.ticker,
        sm.spglobal_company_id,
        sm.fiscal_year,
        sm.fiscal_period,
        sm.period_start_date,
        sm.period_end_date,
        sm.report_date,
        sm.line_item,
        sm.line_item_description,
        sm.capiq_data_item_id,
        -- Convert effective_tax_rate from percentage to decimal
        case
            when coalesce(vm.mapped_line_item_key, lower(regexp_replace(coalesce(vm.display_name_override, sm.line_item), '[^a-zA-Z0-9]', '_'))) = 'effective_tax_rate'
            then sm.value / 100
            else sm.value
        end as value,
        sm.currency,
        sm.statement_type,
        sm.source_section,
        sm.presentation_order,
        sm.item_order,
        sm.section_order,
        sm.is_gaap,
        sm.is_not_meaningful,
        sm.source_system,
        sm.mapping_source,
        vm.mapped_line_item_key,
        vm.action,
        -- Display name: mapping override > structure > cleaned source name
        coalesce(
            vm.display_name_override,
            st.display_name,
            regexp_replace(sm.line_item, '(, Total( - CF)?| - \\(CF\\)| - CF| \\(CF\\))$', '')
        ) as display_name,
        -- Line item key: mapped key > generated from name
        coalesce(
            vm.mapped_line_item_key,
            lower(regexp_replace(coalesce(vm.display_name_override, sm.line_item), '[^a-zA-Z0-9]', '_'))
        ) as line_item_key,
        -- Structure metadata
        coalesce(vm.mapping_section, st.section, 'unclassified') as section,
        coalesce(vm.mapping_parent_key, st.parent_key) as parent_key,
        coalesce(st.line_type, 'detail') as line_type,
        coalesce(st.depth, 2) as depth,
        coalesce(st.sort_order, sm.presentation_order) as sort_order
    from source_metrics sm
    left join vendor_mapping vm
        on sm.mapping_source = vm.mapping_source
        and sm.statement_type = vm.statement_type
        and sm.presentation_order between vm.range_start and vm.range_end
    left join structure st
        on vm.mapped_line_item_key = st.line_item_key
        and sm.statement_type = st.statement_type
),

-- Filter excluded items
filtered as (
    select * from classified
    where coalesce(action, 'include') != 'exclude'
),

-- Generate synthetic subtotals for parent_keys that don't have a corresponding row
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
        max(f.mapping_source) as mapping_source,
        null as mapped_line_item_key,
        'include' as action,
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
      -- Only create synthetic subtotal if no actual subtotal exists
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

-- Free Cash Flow = Cash from Operations + Capital Expenditure (CapEx is negative)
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
        'Operating Cash Flow minus Capital Expenditure' as line_item_description,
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
        max(mapping_source) as mapping_source,
        'free_cash_flow' as mapped_line_item_key,
        'include' as action,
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
    -- Primary Key
    unique_id,

    -- Identifiers
    cik,
    ticker,
    spglobal_company_id,

    -- Time dimensions
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    report_date,

    -- Line item identification
    line_item_key,
    display_name,
    original_line_item,
    line_item_description,
    capiq_data_item_id,

    -- Classification
    statement_type,
    source_section,

    -- Structure (for UI rendering and hierarchy)
    section,
    parent_key,
    line_type,
    depth,

    -- Value
    value,
    currency,

    -- Ordering
    presentation_order,
    section_order,
    item_order,
    sort_order,

    -- Flags
    is_gaap,
    is_not_meaningful,

    -- Metadata
    source_system,
    current_timestamp() as updated_at

from combined
