{{
    config(
        materialized="table",
        cluster_by=["ticker", "fiscal_year"],
        database="SILVER",
        snowflake_warehouse="EQUITIES_S",
        schema="PRIVATE_COMPANY",
        tags=["nextgen_equities"]
    )
}}

/*
    SILVER layer: Private Company Financial Metrics

    Reads from DLT_LANDING.PRIVATE_COMPANY_EXTRACTION.RAW_METRICS,
    deduplicates by unique_id on latest extraction, and maps to the
    32-column schema matching SILVER.SEC_EDGAR.SILVER_SEC_XBRL_FILINGS
    for cross-source compatibility.

    XBRL-specific columns are NULLed. SOURCE_SYSTEM = 'priv_extract'.
*/

with source as (
    select *
    from {{ source('DLT_PRIVATE_COMPANY_EXTRACTION', 'RAW_METRICS') }}
    where ticker is not null
      and metric_name_raw is not null
),

deduped as (
    select *
    from source
    qualify row_number() over (
        partition by unique_id
        order by extraction_ts desc
    ) = 1
),

mapped as (
    select
        unique_id,

        {# XBRL-specific (NULL for private company extractions) #}
        null::varchar as accession_number,

        {# Company identification #}
        upper(ticker) as ticker,
        company_name,

        {# Period — calendar_year maps to fiscal_year, calendar_period maps to fiscal_period #}
        calendar_year as fiscal_year,
        case
            when upper(calendar_period) in ('Q1', 'Q2', 'Q3', 'Q4') then upper(calendar_period)
            when upper(period_type) in ('ANNUAL', 'FY') then 'FY'
            when upper(calendar_period) = 'FY' then 'FY'
            else upper(calendar_period)
        end as fiscal_period,
        null::date as period_start_date,
        null::date as period_end_date,
        try_cast(source_publication_date as date) as filing_date,
        try_cast(source_publication_date as date) as report_date,

        {# Metric identification #}
        null::varchar as concept,
        metric_name_raw as concept_name,
        metric_name_raw as label,

        {# Value #}
        value_numeric as value,
        coalesce(nullif(trim(unit), ''), nullif(trim(currency), ''), 'USD') as currency,

        {# Statement classification #}
        {{ derive_statement_type('metric_name_raw') }} as statement_type,
        metric_category as statement_description,
        null::float as presentation_order,
        null::varchar as parent_concept,
        null::varchar as balance,

        {# Flags #}
        false as is_gaap,
        false as is_derived,
        false as is_amendment,

        {# Document info #}
        source_type as form_type,
        source_url as primary_document_url,
        null::varchar as xbrl_instance_url,
        null::varchar as html_anchor_id,

        {# Source tracking #}
        source_section as source_line,
        'priv_extract' as source_system,
        extraction_ts as ingested_at

    from deduped
    where value_numeric is not null
      and calendar_year is not null
)

select
    unique_id,
    accession_number,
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
    value,
    currency,
    statement_type,
    statement_description,
    presentation_order,
    parent_concept,
    balance,
    is_gaap,
    is_derived,
    is_amendment,
    form_type,
    primary_document_url,
    xbrl_instance_url,
    html_anchor_id,
    source_line,
    source_system,
    ingested_at
from mapped
qualify row_number() over (
    partition by
        ticker,
        {{ normalize_concept_name('concept_name') }},
        fiscal_year,
        fiscal_period
    order by
        ingested_at desc
) = 1
