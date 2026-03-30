{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_L",
        schema="EQUITIES",
        tags=["nextgen_equities"]
    )
}}

/*
    Final internal financial metrics with QA corrections and fiscal bounds applied.

    1. QA corrections: value overrides from the QA corrections table.
       source_system becomes 'qa_corrected | <original_source>' for corrected rows.

    2. Fiscal bounds: canonical period dates from ticker_fiscal_bounds take priority
       over existing period_start_date / period_end_date via coalesce.

    3. value_type: derived from whether the row's fiscal period falls within the
       ticker's known bounds range:
       - Before the earliest period → 'pre-ipo'
       - After the latest period   → 'outlook'
       - Within range              → 'actual'

    Source: ref('fact_equities_internal_financial_metrics_post_temporal')
          + source('DLT_QA_CORRECTIONS', 'EQUITIES_FINANCIAL_DATA_QA_CORRECTIONS')
          + source('DLT_TICKER_FISCAL_BOUNDS', 'EQUITIES_TICKER_FISCAL_BOUNDS')
*/

with base as (
    select * from {{ ref('fact_equities_internal_financial_metrics_post_temporal') }}
),

{# ── QA corrections from latest DLT load ── #}
qa_raw as (
    select
        ticker,
        try_cast(fiscal_year as integer) as fiscal_year,
        fiscal_period,
        artemis_metric,
        try_cast(actual_fixed_value as number(38, 10)) as fixed_value,
        _dlt_load_id
    from {{ source('DLT_QA_CORRECTIONS', 'EQUITIES_FINANCIAL_DATA_QA_CORRECTIONS') }}
    where _dlt_load_id = (
        select max(_dlt_load_id)
        from {{ source('DLT_QA_CORRECTIONS', 'EQUITIES_FINANCIAL_DATA_QA_CORRECTIONS') }}
    )
    and actual_fixed_value is not null
    and try_cast(actual_fixed_value as number(38, 10)) is not null
),

{# ── Dedup QA corrections: one per (ticker, fy, fp, metric), most recent wins ── #}
qa_deduped as (
    select *
    from qa_raw
    qualify row_number() over (
        partition by ticker, fiscal_year, fiscal_period, artemis_metric
        order by _dlt_load_id desc
    ) = 1
),

{# ── Canonical fiscal period dates ── #}
fiscal_bounds as (
    select
        ticker,
        fiscal_year,
        fiscal_period,
        try_cast(period_start_date as date) as period_start_date,
        try_cast(period_end_date as date) as period_end_date
    from {{ source('DLT_TICKER_FISCAL_BOUNDS', 'EQUITIES_TICKER_FISCAL_BOUNDS') }}
),

{# ── Per-ticker min/max fiscal period for value_type classification.
     FY gets the same ordinal as Q4 (both represent year-end) so that
     FY 2025 is within range when bounds only contain Q1-Q4 2025. ── #}
ticker_ranges as (
    select
        ticker,
        min(fiscal_year * 10 + case fiscal_period
            when 'Q1' then 1 when 'Q2' then 2 when 'Q3' then 3
            when 'Q4' then 4 when 'FY' then 4 else 0 end) as min_period_key,
        max(fiscal_year * 10 + case fiscal_period
            when 'Q1' then 1 when 'Q2' then 2 when 'Q3' then 3
            when 'Q4' then 4 when 'FY' then 4 else 0 end) as max_period_key
    from fiscal_bounds
    group by ticker
)

select
    b.unique_id,
    b.accession_number,
    b.cik,
    b.ticker,
    b.company_name,
    b.fiscal_year,
    b.fiscal_period,
    coalesce(fb.period_start_date, b.period_start_date) as period_start_date,
    coalesce(fb.period_end_date, b.period_end_date) as period_end_date,
    b.filing_date,
    b.report_date,
    b.concept,
    b.artemis_metric,
    b.label,
    coalesce(qa.fixed_value, b.value) as value,
    b.unit,
    b.statement_type,
    b.statement_description,
    b.presentation_order,
    b.parent_concept,
    b.balance,
    b.is_gaap,
    b.is_derived,
    b.is_amendment,
    b.form_type,
    b.primary_document_url,
    b.xbrl_instance_url,
    b.html_anchor_id,
    b.source_line,
    b.source_document,
    case
        when qa.fixed_value is not null
        then 'qa_corrected | ' || coalesce(b.source_system, 'unknown')
        else b.source_system
    end as source_system,
    b.ingested_at,
    case
        when tr.ticker is null then 'actual'
        when b.fiscal_year * 10 + case b.fiscal_period
                when 'Q1' then 1 when 'Q2' then 2 when 'Q3' then 3
                when 'Q4' then 4 when 'FY' then 4 else 0 end > tr.max_period_key
            then 'outlook'
        when b.fiscal_year * 10 + case b.fiscal_period
                when 'Q1' then 1 when 'Q2' then 2 when 'Q3' then 3
                when 'Q4' then 4 when 'FY' then 4 else 0 end < tr.min_period_key
            then 'pre-ipo'
        else 'actual'
    end as value_type
from base b
left join qa_deduped qa
    on b.ticker = qa.ticker
    and b.fiscal_year = qa.fiscal_year
    and b.fiscal_period = qa.fiscal_period
    and b.artemis_metric = qa.artemis_metric
left join fiscal_bounds fb
    on b.ticker = fb.ticker
    and b.fiscal_year = fb.fiscal_year
    and b.fiscal_period = fb.fiscal_period
left join ticker_ranges tr
    on b.ticker = tr.ticker
