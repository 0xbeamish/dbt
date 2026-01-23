{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_L",
        schema="EQUITIES"
    )
}}

with active_companies as (
    select cik, ticker
    from {{ ref('gold_equity_companies_metadata') }}
    where is_active = true
),

translations as (
    select * from {{ ref('stg_vendor_translations') }}
),

source_metrics as (
    select
        fm.*,
        ac.ticker,
        case when fm.source_system = 'spglobal_capiq' then 'capiq' else fm.source_system end as vendor
    from {{ ref('gold_capiq_financial_metrics') }} fm
    inner join active_companies ac on fm.cik = ac.cik
),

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

all_matches as (
    select * from id_matches
    union all
    select * from string_matches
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
