{{
    config(
        materialized="incremental",
        unique_key=["fact_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "period_end_date"],
        database="BRONZE",
        snowflake_warehouse="EQUITIES_L",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

/*
    BRONZE layer: SEC EDGAR XBRL Facts

    Joins the document-oriented XBRL tables into enriched, relational fact rows.
    Filters to numeric, non-nil financial statement facts across all five core
    statements (IS, BS, CF, stockholders' equity, comprehensive income).

    Grain: one row per (filing, concept, context, statement role). A concept that
    appears on multiple statements (e.g. Net Income on IS and CF) gets a separate
    row for each, enabling faithful reconstruction of every statement as filed.

    Consolidated facts only — dimensional breakdowns (segments, hypercubes)
    are excluded and belong in a separate model.

    Sources: DLT_LANDING.raw_sec_xbrl_filings (facts, filing_metadata,
             statement_roles, presentation_relationships, statement_mappings,
             concepts)

    Traceability fields from source:
      - filing_metadata.primary_document_url, filing_metadata.xbrl_instance_url
      - facts.html_anchor_id, facts.source_line, facts.source_file

    Key Snowflake types from DLT:
      - facts.PERIOD: VARIANT (not TEXT)
      - facts.DIMENSIONS: VARIANT (not TEXT)
      - filing_metadata.FILING_DATE / REPORT_DATE: TEXT (not DATE)
      - filing_metadata.EXTRACTION_TIMESTAMP: TIMESTAMP_TZ
      - presentation_relationships.ORDER: FLOAT
*/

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
        fm.xbrl_instance_url,
        fm.extraction_timestamp
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_filing_metadata') }} fm
    where fm.form_type in (
        '10-K', '10-K/A', '20-F', '20-F/A',
        '10-Q', '10-Q/A'
    )
    {% if is_incremental() %}
        and fm.extraction_timestamp > (
            select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
            from {{ this }}
        )
    {% endif %}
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
        {# PERIOD is VARIANT — access fields directly with : notation #}
        f.period:type::varchar as period_type,
        try_cast(f.period:start_date::varchar as date) as period_start_date,
        try_cast(f.period:end_date::varchar as date) as period_end_date,
        try_cast(f.period:instant::varchar as date) as period_instant,
        f.html_anchor_id,
        f.source_line,
        f.source_file,
        f.dimensions
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_facts') }} f
    where f.is_numeric = true
        and (f.is_nil = false or f.is_nil is null)
        and f.value is not null
        and try_cast(f.value as float) is not null
        {# Consolidated only: dimensional breakdowns (segments, hypercubes)
           belong in a separate model #}
        and (f.dimensions is null or array_size(f.dimensions) = 0)
        {% if is_incremental() %}
            and f.accession_number in (select accession_number from filing_metadata)
        {% endif %}
),

presentation as (
    select
        pr.accession_number,
        pr.child_concept,
        pr.parent_concept,
        pr."ORDER" as presentation_order,
        pr.role_uri,
        {# -- Composite global order for single-column statement reconstruction.
              The XBRL presentation tree is rooted at *LineItems. Direct children
              of LineItems are either top-level facts (Revenue, Net Income) or
              abstract section headers (OperatingExpensesAbstract). Their ORDER
              under LineItems defines the global section sequence.

              - Direct children of *LineItems: own_order * 1000
                (Revenue=1000, OperatingIncome=3000, NetIncome=7000)
              - Children of abstract sections: parent_order * 1000 + own_order
                (Labor=2001, Marketing=2002, Interest=4001)

              This interleaves top-level facts and section contents correctly. -- #}
        case
            when pr.parent_concept ilike '%LineItems'
            then pr."ORDER" * 1000
            else coalesce(pr_parent."ORDER", pr."ORDER") * 1000 + pr."ORDER"
        end as global_presentation_order
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_presentation_relationships') }} pr
    left join {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_presentation_relationships') }} pr_parent
        on pr.accession_number = pr_parent.accession_number
        and pr.parent_concept = pr_parent.child_concept
        and pr.role_uri = pr_parent.role_uri
    {% if is_incremental() %}
    where pr.accession_number in (select accession_number from filing_metadata)
    {% endif %}
    qualify row_number() over (
        partition by pr.accession_number, pr.child_concept, pr.role_uri
        order by global_presentation_order asc
    ) = 1
),

statement_roles as (
    select
        sr.accession_number,
        sr.role_uri,
        sr.description
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_statement_roles') }} sr
    where sr.category = 'Statement'
    {% if is_incremental() %}
        and sr.accession_number in (select accession_number from filing_metadata)
    {% endif %}
),

statement_types as (
    select
        sm.description,
        sm.statement_type
    from {{ source('EDGAR_STATEMENT_MAPPINGS', 'statement_mappings') }} sm
),

concepts as (
    select
        c.accession_number,
        c.qname,
        c.balance
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_concepts') }} c
    where c.is_abstract = false
    {% if is_incremental() %}
        and c.accession_number in (select accession_number from filing_metadata)
    {% endif %}
),

enriched as (
    select
        md5(coalesce(f.accession_number, '') || '|' || coalesce(f.concept, '') || '|' || coalesce(f.context_ref, '') || '|' || coalesce(pr.role_uri, '')) as fact_id,

        {# Filing identifiers #}
        f.accession_number,
        fm.cik,
        fm.ticker,
        fm.company_name,
        fm.primary_document_url,
        fm.xbrl_instance_url,

        {# Filing info #}
        fm.form_type,
        fm.filing_date,
        fm.report_date,
        fm.fiscal_year_end,

        {# Fact data #}
        f.context_ref,
        f.concept,
        f.concept_name,
        f.label,
        f.terse_label,
        try_cast(f.value as float) as value,
        f.unit_ref,
        f.decimals,
        f.html_anchor_id,
        f.source_line,
        f.source_file,

        {# Period info — coalesce instant into start/end for uniform interface #}
        f.period_type,
        coalesce(f.period_start_date, f.period_instant) as period_start_date,
        coalesce(f.period_end_date, f.period_instant) as period_end_date,

        {# Statement classification #}
        st.statement_type,
        sr.description as statement_description,
        pr.global_presentation_order as presentation_order,
        pr.parent_concept,
        pr.role_uri,

        {# Derived flags #}
        case
            when f.concept ilike 'us-gaap:%'
                or f.concept ilike 'ifrs-full:%'
                or f.concept ilike 'dei:%'
            then true
            else false
        end as is_gaap,

        {# Debit/credit sign convention from taxonomy #}
        co.balance,

        {# Metadata #}
        'sec_edgar' as source_system,
        fm.extraction_timestamp as ingested_at,
        fm.extraction_timestamp as updated_at,
        md5(
            coalesce(f.accession_number, '') || '|'
            || coalesce(f.concept, '') || '|'
            || coalesce(f.context_ref, '') || '|'
            || coalesce(f.value, '') || '|'
            || coalesce(f.unit_ref, '') || '|'
            || coalesce(pr.role_uri, '')
        ) as source_row_hash

    from facts f
    inner join filing_metadata fm
        on f.accession_number = fm.accession_number
    inner join presentation pr
        on f.accession_number = pr.accession_number
        and f.concept = pr.child_concept
    inner join statement_roles sr
        on pr.accession_number = sr.accession_number
        and pr.role_uri = sr.role_uri
    left join statement_types st
        on sr.description = st.description
    left join concepts co
        on f.accession_number = co.accession_number
        and f.concept = co.qname
)

select *
from enriched
where statement_type in (
    'income_statement', 'balance_sheet', 'cashflow_statement',
    'stockholders_equity', 'comprehensive_income_statement'
)
{# Within a single statement, a concept may have multiple parents in the
   presentation tree. Keep one row per concept per statement (lowest order). #}
qualify row_number() over (
    partition by accession_number, concept, context_ref, role_uri
    order by presentation_order asc nulls last
) = 1
