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

    Combines two sources into a single fact table:
    1. SILVER.SEC_EDGAR.silver_sec_xbrl_filings  (source_system = 'sec_edgar')
    2. GOLD.NON_GAAP.gold_non_gaap_financial_metrics (source_system = 'ir_extract')

    IR extract rows inherit period_start_date / period_end_date from XBRL
    when a matching (ticker, fiscal_year, fiscal_period) exists.
*/

with dim_companies as (
    select
        ticker,
        cik,
        company_name
    from {{ ref('dim_equity_companies') }}
),

xbrl as (
    select
        unique_id,
        accession_number,
        ticker,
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
    from {{ ref('silver_sec_xbrl_filings') }}
),

xbrl_periods as (
    select
        ticker,
        fiscal_year,
        fiscal_period,
        period_start_date,
        period_end_date
    from xbrl
    where period_start_date is not null
      and period_end_date is not null
    qualify row_number() over (
        partition by ticker, fiscal_year, fiscal_period
        order by filing_date desc
    ) = 1
),

ir_extract as (
    select
        ir.unique_id,
        ir.accession_number,
        ir.ticker,
        ir.fiscal_year,
        ir.fiscal_period,
        xp.period_start_date,
        xp.period_end_date,
        ir.filing_date,
        ir.report_date,
        ir.concept,
        ir.concept_name,
        ir.label,
        ir.value,
        ir.currency,
        ir.statement_type,
        ir.statement_description,
        null as presentation_order, {# IR extracts have no statement ordering #}
        ir.parent_concept,
        ir.balance,
        ir.is_gaap,
        ir.is_derived,
        ir.is_amendment,
        'InvestorPresentation' as form_type, {# all IR extracts come from investor presentations #}
        ir.primary_document_url,
        ir.xbrl_instance_url,
        ir.html_anchor_id,
        ir.source_line,
        ir.source_system,
        ir.ingested_at
    from {{ ref('gold_non_gaap_financial_metrics') }} ir
    left join xbrl_periods xp
        on ir.ticker = xp.ticker
        and ir.fiscal_year = xp.fiscal_year
        and ir.fiscal_period = xp.fiscal_period
),

/*
    Metric mappings from dim_internal_equity_data_mappings (already deduped).
    Ticker-specific mappings take priority over global (NULL ticker).
*/
best_ticker_mappings as (
    select
        lower(raw_metric_name) as raw_name_lower,
        metric_key,
        ticker
    from {{ ref('dim_internal_equity_data_mappings') }}
    where ticker is not null
),
best_global_mappings as (
    select
        lower(raw_metric_name) as raw_name_lower,
        metric_key
    from {{ ref('dim_internal_equity_data_mappings') }}
    where ticker is null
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
        ir.ticker,
        ir.fiscal_year,
        coalesce(ir.fiscal_period, xb.fiscal_period) as fiscal_period,
        ir.period_start_date,
        ir.period_end_date,
        ir.filing_date,
        ir.report_date,
        ir.concept,
        ir.concept_name,
        ir.label,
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
    d.unique_id,
    d.accession_number,
    dc.cik,
    d.ticker,
    dc.company_name,
    d.fiscal_year,
    d.fiscal_period,
    d.period_start_date,
    d.period_end_date,
    d.filing_date,
    d.report_date,
    d.concept,
    coalesce(tm.metric_key, gm.metric_key) as artemis_metric,
    d.label,
    d.value,
    d.currency as unit,
    d.statement_type,
    d.statement_description,
    d.presentation_order,
    d.parent_concept,
    d.balance,
    d.is_gaap,
    d.is_derived,
    d.is_amendment,
    d.form_type,
    d.primary_document_url,
    d.xbrl_instance_url,
    d.html_anchor_id,
    d.source_line,
    d.source_system,
    d.ingested_at
from deduped d
left join dim_companies dc
    on d.ticker = dc.ticker
left join best_ticker_mappings tm
    on lower(d.label) = tm.raw_name_lower
    and d.ticker = tm.ticker
left join best_global_mappings gm
    on lower(d.label) = gm.raw_name_lower
where d._dedup_rn = 1
