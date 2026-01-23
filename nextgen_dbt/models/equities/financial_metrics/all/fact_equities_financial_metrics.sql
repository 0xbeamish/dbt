{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_L",
        schema="EQUITIES"
    )
}}

/*
    Unified Financial Metrics Fact Table

    Joins source metrics with TWO mapping systems:
    1. dim_line_items (via stg_vendor_translations) - Standard financial statement items (IS/BS/CF)
    2. gold_equity_metric_mapping - Non-standard metrics (segment revenue, KPIs, Visible Alpha, etc.)

    Match priority:
    1. ID-range match (presentation_order) → dim_line_items
    2. String match (metric_name) → dim_line_items
    3. Metric mapping fallback → gold_equity_metric_mapping (for non-FS metrics)
*/

with active_companies as (
    select cik, ticker
    from {{ ref('gold_equity_companies_metadata') }}
    where is_active = true
),

translations as (
    select * from {{ ref('stg_vendor_translations') }}
),

metric_mappings as (
    select * from {{ ref('gold_equity_metric_mapping') }}
),

source_metrics as (
    select
        fm.*,
        ac.ticker,
        case when fm.source_system = 'spglobal_capiq' then 'capiq' else fm.source_system end as vendor
    from {{ ref('gold_capiq_financial_metrics') }} fm
    inner join active_companies ac on fm.cik = ac.cik
),

-- Priority 1: ID-range matches (standard FS items)
id_matches as (
    select
        sm.unique_id,
        t.line_item_key,
        t.include_exclude,
        t.display_name_override,
        t.section as mapped_section,
        t.parent_key as mapped_parent_key
    from source_metrics sm
    inner join translations t
        on sm.vendor = t.vendor
        and sm.statement_type = t.statement_type
        and t.match_type = 'id_range'
        and sm.presentation_order between t.range_start and t.range_end
),

-- Priority 2: String matches (standard FS items)
string_matches as (
    select
        sm.unique_id,
        t.line_item_key,
        t.include_exclude,
        t.display_name_override,
        t.section as mapped_section,
        t.parent_key as mapped_parent_key
    from source_metrics sm
    inner join translations t
        on sm.vendor = t.vendor
        and sm.statement_type = t.statement_type
        and t.match_type = 'string'
        and lower(sm.metric_name) = t.match_string
    where sm.unique_id not in (select unique_id from id_matches)
),

-- Priority 3: Metric mapping fallback (non-standard metrics like segment revenue, VA data)
metric_mapping_matches as (
    select
        sm.unique_id,
        mm.metric_key as line_item_key,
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
)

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
    m.line_item_key,
    coalesce(m.display_name_override, d.display_name, sm.metric_name) as display_name,
    coalesce(m.mapped_section, d.section) as section,
    coalesce(m.mapped_parent_key, d.parent_key) as parent_key,
    d.line_type,
    d.depth,
    coalesce(d.sort_order, (sm.presentation_order % 10000) / 10) as sort_order,
    coalesce(m.include_exclude, 'include') as include_exclude,
    sm.metric_name as original_metric_name,
    sm.metric_description,
    sm.capiq_data_item_id,
    sm.presentation_order,
    sm.section_name,
    sm.value,
    sm.currency,
    sm.statement_type,
    sm.is_gaap,
    sm.is_restated,
    sm.is_not_meaningful,
    sm.is_amendment,
    sm.source_system as data_source
from source_metrics sm
left join all_matches m on sm.unique_id = m.unique_id
left join {{ ref('dim_line_items') }} d
    on m.line_item_key = d.line_item_key
    and sm.statement_type = d.statement_type
