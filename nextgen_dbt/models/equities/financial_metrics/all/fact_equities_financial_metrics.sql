{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_XS",
        schema="EQUITIES"
    )
}}

/*
    Unified Financial Metrics Model (Standardized Layer)

    This model provides a standardized interface for ALL financial metrics
    across all data sources, filtered to active companies only.

    Currently supports:
    - Capital IQ (S&P Global) - GAAP financial statement data (source_system='spglobal_capiq')
    - Visible Alpha - Non-GAAP/Adjusted metrics (source_system='visible_alpha')

    Schema Contract:
    - unique_id: Unique identifier for each metric observation
    - cik: SEC CIK identifier (foreign key to company dimension)
    - ticker: Stock ticker symbol
    - fiscal_year: Fiscal year of the reported period
    - fiscal_period: FY (annual), Q1-Q4 (quarterly), H1-H2 (semi-annual), etc.
    - period_start_date: Start of the reporting period
    - period_end_date: End of the reporting period
    - report_date: Date the filing was published
    - metric_key: Artemis canonical metric identifier (nullable if no mapping exists)
    - metric_friendly_name: Human-readable standardized metric name (nullable if no mapping exists)
    - original_metric_name: Original metric name from source
    - value: The metric value (scaled to actual numbers)
    - currency: ISO currency code (USD, EUR, etc.)
    - statement_type: IS (income statement), BS (balance sheet), CF (cash flow), etc.
    - is_gaap: Whether the metric is GAAP compliant (false for Visible Alpha non-GAAP)
    - data_source: Source of the data (spglobal_capiq, visible_alpha, etc.)
*/

with active_companies as (
    select
        cik,
        ticker
    from {{ ref('gold_equity_companies_metadata') }}
    where is_active = true
),

metric_mappings as (
    select
        metric_key,
        metric_friendly_name,
        original_metric_name_lower,
        source
    from {{ ref('gold_equity_metric_mapping') }}
),

-- Capital IQ + Visible Alpha data (unified in gold_capiq_financial_metrics)
all_sources as (
    select
        fm.unique_id,
        fm.cik,
        ac.ticker,
        fm.spglobal_company_id,
        fm.fiscal_year,
        fm.fiscal_period,
        fm.period_start_date,
        fm.period_end_date,
        fm.report_date,
        fm.metric_name as original_metric_name,
        fm.metric_description,
        fm.capiq_data_item_id,
        fm.value,
        fm.currency,
        fm.statement_type,
        fm.section_name,
        fm.presentation_order,
        fm.is_gaap,
        fm.is_restated,
        fm.is_not_meaningful,
        fm.is_amendment,
        fm.source_system as data_source
    from {{ ref('gold_capiq_financial_metrics') }} fm
    inner join active_companies ac
        on fm.cik = ac.cik
),

-- Join to metric mappings based on source and metric name (LEFT JOIN to keep all metrics)
with_mapping as (
    select
        s.unique_id,
        s.cik,
        s.ticker,
        s.spglobal_company_id,
        s.fiscal_year,
        s.fiscal_period,
        s.period_start_date,
        s.period_end_date,
        s.report_date,
        mm.metric_key,
        mm.metric_friendly_name,
        s.original_metric_name,
        s.metric_description,
        s.capiq_data_item_id,
        s.value,
        s.currency,
        s.statement_type,
        s.section_name,
        s.presentation_order,
        s.is_gaap,
        s.is_restated,
        s.is_not_meaningful,
        s.is_amendment,
        s.data_source
    from all_sources s
    left join metric_mappings mm
        on lower(s.original_metric_name) = mm.original_metric_name_lower
        and s.data_source = mm.source
)

select * from with_mapping
