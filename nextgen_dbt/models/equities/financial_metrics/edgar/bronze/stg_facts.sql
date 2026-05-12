{{
    config(
        materialized="incremental",
        unique_key=["fact_id"],
        incremental_strategy="merge",
        cluster_by=["cik"],
        database="BRONZE",
        snowflake_warehouse="EQUITIES_XS",
        schema="SEC_EDGAR",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

{%- set lookback_days = get_lookback_days() -%}

{#
    Staging layer: SEC EDGAR XBRL Facts

    Joins raw facts to filing metadata and deduplicates to one row per
    (accession_number, concept, context_ref). This is the shared base for
    all downstream EDGAR models.

    The dimensions VARIANT array is preserved here and flattened in
    stg_fact_dimensions.

    Form-filter policy: filters to canonical periodic reports (10-K/Q, 20-F,
    S-1, 40-F + amendments) — facts only come from these forms. Counterpart
    linkbase staging models (stg_definitions, stg_presentation) intentionally
    do NOT filter; they cover linkbases for all filings (8-K/A, exhibits,
    proxies) because downstream silver_*_tree models depend on the unfiltered
    set. Don't add the linkbase models to this filter without auditing those
    consumers.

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
            select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '{{ lookback_days }} days'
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
        {# -- round_short_month_days=true: silver_facts_base joins on
             fiscal_year_end as a tiebreaker against dim_fiscal_periods, which
             applies the same rounding. Without it, TRMB-style 52/53-week filers
             (DEI --01-03 here, '12' in dim) drop the tiebreaker. -- #}
        {{ dei_fye_normalized(round_short_month_days=true) }} as fiscal_year_end,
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
