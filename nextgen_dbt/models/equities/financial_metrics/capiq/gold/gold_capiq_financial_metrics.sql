{{
    config(
        materialized="view",
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="CAPIQ",
        tags=["nextgen_equities", "ai_agent_enabled"]
    )
}}

/*
    GOLD layer: S&P Global Financial Metrics (Capital IQ + Visible Alpha)

    Production-grade view over Silver layer.
    Provides clean schema contract for downstream consumption.

    Data Sources:
    1. Capital IQ (source_system='spglobal_capiq') - GAAP financial statement data
    2. Visible Alpha (source_system='visible_alpha') - Non-GAAP/Adjusted metrics

    Schema:
    - unique_id: Unique identifier for this metric observation
    - filing_id: SEC accession number (null for Visible Alpha)
    - cik: Company CIK (FK to company dimension)
    - fiscal_year, fiscal_period
    - period_start_date, period_end_date, report_date
    - capiq_data_item_id, metric_name, metric_description
    - value (already scaled to actual numbers)
    - currency
    - statement_type, section_name, presentation_order
    - is_gaap: true for GAAP metrics, false for non-GAAP/Operating metrics
    - is_restated, is_not_meaningful, is_amendment
    - source_system: 'spglobal_capiq' or 'visible_alpha'

    Source: silver_capiq_financial_metrics
*/

select
    -- Primary Key
    unique_id,

    -- Identifiers
    filing_id,
    cik,

    -- Time dimensions
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    report_date,

    -- The Metric
    capiq_data_item_id,
    metric_name,
    metric_description,

    -- The Value
    value,
    currency,

    -- Classification
    statement_type,
    section_name,
    presentation_order,

    -- Attributes
    is_gaap,
    is_restated,
    is_not_meaningful,
    is_amendment,

    -- Additional context (Capital IQ specific)
    spglobal_company_id,
    form_type,
    restatement_type_name,
    financial_instance_id,
    financial_period_id,

    -- Metadata
    source_system,
    ingested_at,
    updated_at

from {{ ref('silver_capiq_financial_metrics') }}
