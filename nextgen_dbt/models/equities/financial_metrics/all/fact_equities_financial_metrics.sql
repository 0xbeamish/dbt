{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_L",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly", "ai_agent_enabled"],
        group="nextgen_equities_weekly"
    )
}}

/*
    Unified Financial Metrics Fact Table

    Joins source metrics with TWO mapping systems:
    1. dim_equity_financial_statements (via dim_equity_vendor_translations) - Standard financial statement items (IS/BS/CF)
    2. vendor_metric_mapping_seed - Non-standard metrics (segment revenue, KPIs, Visible Alpha, etc.)

    Match priority:
    1. ID-range match (presentation_order) → dim_equity_financial_statements
    2. String match (metric_name) → dim_equity_financial_statements
    3. Metric mapping fallback → vendor_metric_mapping_seed (for non-FS metrics)
*/

with active_companies as (
    select cik, ticker
    from {{ ref('dim_equity_companies') }}
    where is_active = true and price_only is null
),

translations as (
    select * from {{ ref('dim_equity_vendor_translations') }}
),

metric_mappings as (
    select
        vmm.metric_key,
        gem.metric_friendly_name,
        vmm.original_metric_name,
        lower(vmm.original_metric_name) as original_metric_name_lower,
        vmm.source,
        vmm.company_ticker
    from {{ ref('vendor_metric_mapping_seed') }} vmm
    left join {{ ref('dim_equity_metrics') }} gem
        on vmm.metric_key = gem.metric_key
),

source_metrics as (
    select
        fm.unique_id,
        fm.cik,
        fm.spglobal_company_id,
        fm.fiscal_year,
        fm.fiscal_period,
        fm.period_start_date,
        fm.period_end_date,
        fm.report_date,
        fm.capiq_data_item_id,
        fm.metric_name,
        fm.metric_description,
        fm.value,
        fm.currency,
        fm.statement_type,
        fm.section_name,
        fm.presentation_order,
        fm.is_gaap,
        fm.is_not_meaningful,
        fm.source_system,
        ac.ticker
    from {{ ref('gold_capiq_financial_metrics') }} fm
    inner join active_companies ac on fm.cik = ac.cik
),

-- Priority 1: ID-range matches (standard FS items)
id_matches as (
    select
        sm.unique_id,
        t.metric_key,
        t.include_exclude,
        t.display_name_override,
        t.section as mapped_section,
        t.parent_key as mapped_parent_key
    from source_metrics sm
    inner join translations t
        on sm.source_system = t.vendor
        and sm.statement_type = t.statement_type
        and t.match_type = 'id_range'
        and sm.presentation_order between t.range_start and t.range_end
),

-- Priority 2: String matches (standard FS items)
string_matches as (
    select
        sm.unique_id,
        t.metric_key,
        t.include_exclude,
        t.display_name_override,
        t.section as mapped_section,
        t.parent_key as mapped_parent_key
    from source_metrics sm
    inner join translations t
        on sm.source_system = t.vendor
        and sm.statement_type = t.statement_type
        and t.match_type = 'string'
        and lower(sm.metric_name) = t.match_string
    where sm.unique_id not in (select unique_id from id_matches)
),

-- Priority 3: Metric mapping fallback (non-standard metrics like segment revenue, VA data)
metric_mapping_matches as (
    select
        sm.unique_id,
        mm.metric_key,
        'include' as include_exclude,
        mm.metric_friendly_name as display_name_override,
        null as mapped_section,
        null as mapped_parent_key
    from source_metrics sm
    inner join metric_mappings mm
        on lower(sm.metric_name) = mm.original_metric_name_lower
        and sm.source_system = mm.source
    where sm.unique_id not in (select unique_id from id_matches)
      and sm.unique_id not in (select unique_id from string_matches)
),

all_matches as (
    select * from id_matches
    union all
    select * from string_matches
    union all
    select * from metric_mapping_matches
),

metric_overrides as (
    select * from {{ ref('metric_override_seed') }}
)

select
    -- Primary key
    sm.unique_id,

    -- Company identifiers
    sm.cik,
    sm.ticker,
    sm.spglobal_company_id,

    -- Time dimensions
    sm.fiscal_year,
    sm.fiscal_period,
    sm.period_start_date,
    sm.period_end_date,
    sm.report_date,

    -- Metric identification (standardized)
    m.metric_key,
    coalesce(m.display_name_override, d.display_name, sm.metric_name) as display_name,
    sm.metric_name as original_metric_name,
    sm.metric_description,
    sm.capiq_data_item_id,

    -- Classification
    sm.statement_type,
    sm.section_name,
    coalesce(m.mapped_section, d.section) as section,
    coalesce(m.mapped_parent_key, d.parent_key) as parent_key,
    d.line_type,
    d.depth,
    sm.presentation_order,
    coalesce(d.sort_order, (sm.presentation_order % 10000) / 10) as sort_order,
    coalesce(m.include_exclude, 'include') as include_exclude,

    -- The value (with override logic applied)
    -- scale: positive value multiplies, negative value divides (e.g., -1000 means divide by 1000)
    case
        when ovr.type = 'replace' then ovr.value
        when ovr.type = 'scale' and ovr.value < 0 then sm.value / abs(ovr.value)
        when ovr.type = 'scale' then sm.value * ovr.value
        else sm.value
    end as value,
    sm.currency,

    -- Attributes
    sm.is_gaap,
    sm.is_not_meaningful,
    sm.source_system as data_source

from source_metrics sm
left join all_matches m on sm.unique_id = m.unique_id
left join {{ ref('dim_equity_financial_statements') }} d
    on m.metric_key = d.line_item_key
    and sm.statement_type = d.statement_type
left join metric_overrides ovr
    on sm.ticker = ovr.ticker
    and m.metric_key = ovr.metric_key
    and (ovr.fiscal_year is null or sm.fiscal_year = ovr.fiscal_year)
    and (ovr.fiscal_period is null or sm.fiscal_period = ovr.fiscal_period)
qualify row_number() over (
    partition by sm.cik, sm.fiscal_year, sm.fiscal_period, m.metric_key
    order by sm.report_date desc nulls last
) = 1
