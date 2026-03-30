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
    Final internal financial metrics with QA corrections applied.

    Reads from fact_equities_internal_financial_metrics_post_temporal and
    applies value overrides from the QA corrections table. Only the value
    and source_system are changed; all other fields are preserved from the
    existing row.

    source_system becomes 'qa_corrected | <original_source>' for corrected rows.

    Source: ref('fact_equities_internal_financial_metrics_post_temporal')
          + source('DLT_QA_CORRECTIONS', 'EQUITIES_FINANCIAL_DATA_QA_CORRECTIONS')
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
)

select
    b.unique_id,
    b.accession_number,
    b.cik,
    b.ticker,
    b.company_name,
    b.fiscal_year,
    b.fiscal_period,
    b.period_start_date,
    b.period_end_date,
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
    b.value_type
from base b
left join qa_deduped qa
    on b.ticker = qa.ticker
    and b.fiscal_year = qa.fiscal_year
    and b.fiscal_period = qa.fiscal_period
    and b.artemis_metric = qa.artemis_metric
