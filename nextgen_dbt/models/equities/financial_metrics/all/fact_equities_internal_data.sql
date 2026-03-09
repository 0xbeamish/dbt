{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="EQUITIES",
        tags=["nextgen_equities"]
    )
}}

/*
    Unified internal financial data: SEC XBRL filings + Artemis IR extractions.

    Combines two gold-layer sources with identical 32-column schema:
    1. GOLD.SEC_EDGAR.gold_sec_xbrl_filings (source_system varies)
    2. GOLD.NON_GAAP.gold_non_gaap_financial_metrics (source_system = 'ir_extract')
*/

with xbrl as (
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
        is_amendment,
        form_type,
        primary_document_url,
        xbrl_instance_url,
        html_anchor_id,
        source_line,
        source_system,
        ingested_at
    from {{ ref('silver_sec_xbrl_filings') }}
),

ir_extract as (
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
        is_amendment,
        form_type,
        primary_document_url,
        xbrl_instance_url,
        html_anchor_id,
        source_line,
        source_system,
        ingested_at
    from {{ ref('gold_non_gaap_financial_metrics') }}
),

/*
    Precision upgrade: when an ir_extract value is a rounded version of an EDGAR value
    (within 5% tolerance), replace it with the precise EDGAR value so dedup can collapse them.
    e.g. IR says $25M, EDGAR says $25.55M → treat as same metric, keep EDGAR's precision.

    Also handles:
    - Normalized concept names: "Repayments of term debt" matches "Repayments of Long-Term Debt"
    - Absolute value matching: sign differences between sources are tolerated
    - Null fiscal_period: IR rows with null fiscal_period can match any EDGAR period
      and inherit the EDGAR fiscal_period when matched
*/
ir_extract_upgraded as (
    select
        ir.unique_id,
        ir.accession_number,
        ir.cik,
        ir.ticker,
        ir.company_name,
        ir.fiscal_year,
        coalesce(ir.fiscal_period, xb.fiscal_period) as fiscal_period,
        ir.period_start_date,
        ir.period_end_date,
        ir.filing_date,
        ir.report_date,
        ir.concept,
        ir.concept_name,
        ir.label,
        ir.terse_label,
        coalesce(xb.value, ir.value) as value,
        ir.currency,
        ir.statement_type,
        ir.statement_description,
        ir.presentation_order,
        ir.parent_concept,
        ir.balance,
        ir.is_gaap,
        ir.is_derived,
        ir.is_amendment,
        ir.form_type,
        ir.primary_document_url,
        ir.xbrl_instance_url,
        ir.html_anchor_id,
        ir.source_line,
        ir.source_system,
        ir.ingested_at
    from ir_extract ir
    left join (
        select distinct
            ticker,
            {{ normalize_concept_name('concept_name') }} as norm_concept_name,
            fiscal_year,
            fiscal_period,
            value
        from xbrl
        where value != 0
    ) xb
        on ir.ticker = xb.ticker
        and {{ normalize_concept_name('ir.concept_name') }} = xb.norm_concept_name
        and ir.fiscal_year = xb.fiscal_year
        and (ir.fiscal_period = xb.fiscal_period or ir.fiscal_period is null)
        and ir.value != 0
        and abs(abs(ir.value) - abs(xb.value)) / abs(xb.value) <= 0.05
    qualify row_number() over (
        partition by ir.unique_id
        order by abs(abs(ir.value) - abs(xb.value)) asc nulls last
    ) = 1
),

combined as (
    select
        *,
        {{ normalize_concept_name('concept_name') }} as norm_concept_name
    from xbrl
    union all
    select
        *,
        {{ normalize_concept_name('concept_name') }} as norm_concept_name
    from ir_extract_upgraded
),

/*
    Dedup: when EDGAR and IR extract have the same normalized metric name for a given
    ticker/year/period, always prefer EDGAR — even if the values differ.
*/
deduped as (
    select
        *,
        row_number() over (
            partition by ticker, norm_concept_name, fiscal_year, fiscal_period
            order by
                case when source_system != 'ir_extract' then 0 else 1 end,
                case when fiscal_period is not null then 0 else 1 end,
                ingested_at desc
        ) as _dedup_rn
    from combined
)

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
    is_amendment,
    form_type,
    primary_document_url,
    xbrl_instance_url,
    html_anchor_id,
    source_line,
    source_system,
    ingested_at
from deduped
where _dedup_rn = 1
