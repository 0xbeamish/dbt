{{
    config(
        materialized="view",
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

/*
    GOLD layer: SEC EDGAR XBRL Filings

    Pure passthrough view over Silver layer.
    All transformation logic (CI→IS promotion, deduplication) lives in
    fact_equities_financial_statements.

    Source: silver_sec_xbrl_filings
*/

select
    unique_id,
    accession_number,
    cik,
    ticker,
    company_name,
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    filing_date,
    report_date,
    concept,
    concept_name,
    label,
    terse_label,
    value,
    currency,
    statement_type,
    statement_description,
    presentation_order,
    parent_concept,
    balance,
    is_gaap,
    is_derived,
    derivation_method,
    derivation_inputs,
    is_amendment,
    form_type,
    primary_document_url,
    xbrl_instance_url,
    html_anchor_id,
    source_line,
    source_system,
    ingested_at
from {{ ref('silver_sec_xbrl_filings') }}
