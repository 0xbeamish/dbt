{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_L",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly", "ai_agent_enabled"],
        group="nextgen_equities_weekly"
    )
}}

/*
    Final internal financial metrics with QA corrections, fiscal bounds,
    and manual seed overrides applied.

    1. QA corrections: value overrides from the QA corrections table.
       source_system becomes 'qa_corrected | <original_source>' for corrected rows.

    2. Fiscal bounds: canonical period dates from ticker_fiscal_bounds take priority
       over existing period_start_date / period_end_date via coalesce.

    3. Manual overrides: seed-based value/unit overrides that either replace existing
       rows or insert net-new rows. source_system = 'manual_override'. Always wins.

    4. value_type: derived from whether the row's fiscal period falls within the
       ticker's known bounds range:
       - Before the earliest period → 'pre-ipo'
       - After the latest period   → 'outlook'
       - Within range              → 'actual'

    Source: ref('fact_equities_internal_financial_metrics_post_temporal')
          + source('DLT_QA_CORRECTIONS', 'EQUITIES_FINANCIAL_DATA_QA_CORRECTIONS')
          + source('DLT_TICKER_FISCAL_BOUNDS', 'EQUITIES_TICKER_FISCAL_BOUNDS')
          + ref('dim_equity_internal_metric_overrides')
*/

with base as (
    select * from {{ ref('fact_equities_internal_financial_metrics_post_temporal') }}
),

dim_companies as (
    select ticker, cik, company_name
    from {{ ref('dim_equity_companies') }}
    where price_only is null
),

{# ── QA corrections from latest DLT load per ticker ── #}
qa_raw as (
    select
        ticker,
        try_cast(fiscal_year as integer) as fiscal_year,
        fiscal_period,
        artemis_metric,
        try_cast(actual_fixed_value as number(38, 10)) as fixed_value,
        _dlt_load_id
    from {{ source('DLT_QA_CORRECTIONS', 'EQUITIES_FINANCIAL_DATA_QA_CORRECTIONS') }}
    where actual_fixed_value is not null
      and try_cast(actual_fixed_value as number(38, 10)) is not null
    qualify _dlt_load_id = max(_dlt_load_id) over (partition by ticker)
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
),

{# ── Manual seed + QA-agent-approved overrides (consolidated dim) ── #}
manual_overrides as (
    select
        ticker,
        fiscal_year,
        fiscal_period,
        artemis_metric,
        value,
        unit
    from {{ ref('dim_equity_internal_metric_overrides') }}
),

{# ── Base + QA corrections + fiscal bounds (existing pipeline) ── #}
base_enriched as (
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
        coalesce(mo.value, qa.fixed_value, b.value) as value,
        coalesce(mo.unit, b.unit) as unit,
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
        b.source_section,
        b.source_document,
        case
            when mo.ticker is not null then 'manual_override'
            when qa.fixed_value is not null
            then 'qa_corrected | ' || coalesce(b.source_system, 'unknown')
            else b.source_system
        end as source_system,
        b.ingested_at,
        b.xbrl_concept_dimensions,
        0 as _is_override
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
    left join manual_overrides mo
        on b.ticker = mo.ticker
        and b.fiscal_year = mo.fiscal_year
        and b.fiscal_period = mo.fiscal_period
        and b.artemis_metric = mo.artemis_metric
),

{# ── Net-new override rows: seed entries that don't match any existing row ── #}
override_net_new as (
    select
        md5(mo.ticker || '|' || mo.fiscal_year || '|' || mo.fiscal_period || '|' || mo.artemis_metric || '|manual_override') as unique_id,
        null::varchar as accession_number,
        lpad(cast(dc.cik as varchar), 10, '0') as cik,
        mo.ticker,
        dc.company_name,
        mo.fiscal_year,
        mo.fiscal_period,
        fb.period_start_date,
        fb.period_end_date,
        null::date as filing_date,
        null::date as report_date,
        null::varchar as concept,
        mo.artemis_metric,
        mo.value,
        mo.unit,
        null::varchar as statement_type,
        null::varchar as statement_description,
        null::number as presentation_order,
        null::varchar as parent_concept,
        null::varchar as balance,
        null::boolean as is_gaap,
        null::boolean as is_derived,
        null::boolean as is_amendment,
        null::varchar as form_type,
        null::varchar as primary_document_url,
        null::varchar as xbrl_instance_url,
        null::varchar as html_anchor_id,
        null::number as source_line,
        null::varchar as source_section,
        null::varchar as source_document,
        'manual_override' as source_system,
        current_timestamp() as ingested_at,
        null::variant as xbrl_concept_dimensions,
        1 as _is_override
    from manual_overrides mo
    left join base b
        on mo.ticker = b.ticker
        and mo.fiscal_year = b.fiscal_year
        and mo.fiscal_period = b.fiscal_period
        and mo.artemis_metric = b.artemis_metric
    left join dim_companies dc
        on mo.ticker = dc.ticker
    left join fiscal_bounds fb
        on mo.ticker = fb.ticker
        and mo.fiscal_year = fb.fiscal_year
        and mo.fiscal_period = fb.fiscal_period
    where b.ticker is null
),

{# ── Combine existing rows (with overrides applied) + net-new override rows ── #}
combined as (
    select * from base_enriched
    union all
    select * from override_net_new
),

{# ── Canonical units from dim_equity_metrics (re-applied here because
     post_temporal gap-fill rows don't pass through the standardized layer's
     dim_equity_metrics unit join, so they may have null units) ── #}
dim_metric_units as (
    select distinct metric_key, unit as dim_unit
    from {{ ref('dim_equity_metrics') }}
)

select
    combined.unique_id,
    combined.accession_number,
    combined.cik,
    combined.ticker,
    combined.company_name,
    combined.fiscal_year,
    combined.fiscal_period,
    combined.period_start_date,
    combined.period_end_date,
    combined.filing_date,
    combined.report_date,
    combined.concept,
    combined.artemis_metric,
    combined.value,
    coalesce(combined.unit, dmu.dim_unit) as unit,
    combined.statement_type,
    combined.statement_description,
    combined.presentation_order,
    combined.parent_concept,
    combined.balance,
    combined.is_gaap,
    combined.is_derived,
    combined.is_amendment,
    combined.form_type,
    combined.primary_document_url,
    combined.xbrl_instance_url,
    combined.html_anchor_id,
    combined.source_line,
    combined.source_section,
    combined.source_document,
    combined.source_system,
    combined.ingested_at,
    combined.xbrl_concept_dimensions,
    case
        when tr.ticker is null then 'actual'
        when combined.fiscal_year * 10 + case combined.fiscal_period
                when 'Q1' then 1 when 'Q2' then 2 when 'Q3' then 3
                when 'Q4' then 4 when 'FY' then 4 else 0 end > tr.max_period_key
            then 'outlook'
        when combined.fiscal_year * 10 + case combined.fiscal_period
                when 'Q1' then 1 when 'Q2' then 2 when 'Q3' then 3
                when 'Q4' then 4 when 'FY' then 4 else 0 end < tr.min_period_key
            then 'pre-ipo'
        else 'actual'
    end as value_type
from combined
left join dim_metric_units dmu
    on combined.artemis_metric = dmu.metric_key
left join ticker_ranges tr
    on combined.ticker = tr.ticker
