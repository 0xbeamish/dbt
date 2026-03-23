{{
    config(
        materialized="incremental",
        unique_key=["fact_id"],
        incremental_strategy="merge",
        cluster_by=["cik"],
        database="BRONZE",
        snowflake_warehouse="EQUITIES_XS",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

{#
    Staging layer: SEC EDGAR XBRL Facts

    Joins raw facts to filing metadata and deduplicates to one row per
    (accession_number, concept, context_ref). This is the shared base for
    all downstream EDGAR models.

    The dimensions VARIANT array is preserved here and flattened in
    stg_fact_dimensions.

    Sources: DLT_LANDING.raw_sec_xbrl_filings (facts, filing_metadata)
#}

with filing_metadata as (
    select
        fm.accession_number,
        fm.cik,
        fm.ticker,
        fm.company_name,
        fm.form_type,
        try_cast(fm.filing_date as date) as filing_date,
        try_cast(fm.report_date as date) as report_date,
        fm.fiscal_year_end,
        fm.primary_document_url,
        fm.extraction_timestamp
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_filing_metadata') }} fm
    where fm.form_type in (
        '10-K', '10-K/A', '20-F', '20-F/A',
        '10-Q', '10-Q/A',
        'S-1', 'S-1/A',
        '40-F', '40-F/A'
    )
    {% if is_incremental() %}
        and fm.extraction_timestamp > (
            select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
            from {{ this }}
        )
    {% endif %}
),

{# -- DEI fiscal year end: one row per accession.
     Re-parses can produce duplicates so we dedup to max(value). -- #}
dei_fields as (
    select accession_number, max(value) as dei_fiscal_year_end
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_facts') }}
    where concept = 'dei:CurrentFiscalYearEndDate'
    {% if is_incremental() %}
        and accession_number in (select accession_number from filing_metadata)
    {% endif %}
    group by accession_number
),

facts as (
    select
        f.accession_number,
        f.concept,
        f.concept_name,
        f.context_ref,
        f.label,
        f.terse_label,
        f.value,
        f.unit_ref,
        f.decimals,
        f.data_type,
        f.period_type,
        f.period_start_date,
        f.period_end_date,
        f.period_instant,
        f.dimensions,
        f.is_numeric,
        f.is_nil,
        f.html_anchor_id,
        f.source_line,
        f.source_file
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_facts') }} f
    {% if is_incremental() %}
    where f.accession_number in (select accession_number from filing_metadata)
    {% endif %}
),

enriched as (
    select
        md5(
            coalesce(f.accession_number, '') || '|'
            || coalesce(f.concept, '') || '|'
            || coalesce(f.context_ref, '')
        ) as fact_id,

        f.accession_number,
        fm.cik,
        fm.ticker,
        fm.company_name,
        fm.form_type,
        fm.filing_date,
        fm.report_date,
        {# -- Normalize to 2-digit month only. Avoids grain explosion for
             52/53-week filers (AAPL reports --09-25/--09-26/--09-28 across years).
             Fallback: metadata fiscal_year_end is MMDD format (e.g. '1231'),
             left(..., 2) extracts the month. -- #}
        coalesce(
            case
                when dei.dei_fiscal_year_end regexp '^--[0-9]{2}-[0-9]{2}$'
                then substr(dei.dei_fiscal_year_end, 3, 2)
            end,
            left(fm.fiscal_year_end, 2)
        ) as fiscal_year_end,
        fm.primary_document_url,

        f.context_ref,
        f.concept,
        f.concept_name,
        f.label,
        f.terse_label,
        f.value,
        f.unit_ref,
        f.is_numeric,
        f.is_nil,
        f.decimals,
        f.data_type,
        f.period_type,
        f.period_start_date,
        f.period_end_date,
        f.period_instant,
        f.dimensions,
        f.html_anchor_id,
        f.source_line,
        f.source_file,

        fm.extraction_timestamp as ingested_at

    from facts f
    inner join filing_metadata fm
        on f.accession_number = fm.accession_number
    left join dei_fields dei
        on f.accession_number = dei.accession_number
)

select *
from enriched
qualify row_number() over (
    partition by accession_number, concept, context_ref
    order by ingested_at desc
) = 1
