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

    Reads from fact_standardized_internal_financial_metrics (combined XBRL + IR data
    with period dates and value scaling already applied).

    Reads artemis_metric directly from the staging table (populated by Modal
    standardization pipeline). Applies dedup and heuristics.

    ── Processing steps ──

    Dedup (3 levels):
    1. By unique_id — removes exact duplicates, keeps most recently ingested.
    2. By (ticker, normalized concept, fiscal_year, fiscal_period) — collapses EDGAR
       and IR extract rows for the same metric. EDGAR always wins; within the same
       source system, larger absolute value wins.
    3. By (ticker, artemis_metric, fiscal_year, fiscal_period) — after label mapping,
       dedupes rows that map to the same canonical metric. EDGAR always wins regardless
       of label differences. Rows without an artemis_metric are kept as-is.

    Artemis metric:
    - Read directly from the staging table (populated by Modal standardization pipeline).
    - No mapping logic in this model.

    Sign heuristic:
    - If EDGAR has the same metric, use the majority sign from EDGAR rows.
    - Otherwise, use the sign that appears most frequently across all sources.

    Unit heuristic:
    - Same logic as sign: prefer EDGAR's most common unit, else overall majority.

    Junk data filter:
    - Excludes quarterly metrics where period dates are still annual-length (>200 days)
      and the fiscal year has fewer than 5 quarterly metrics.
*/

with dim_companies as (
    select
        ticker,
        cik,
        company_name
    from {{ ref('dim_equity_companies') }}
),

stg as (
    select * from {{ ref('fact_standardized_internal_financial_metrics') }}
),

/* ── Dedup level 1: by unique_id ──
   Removes exact duplicate rows. Keeps most recently ingested. */
deduped_by_id as (
    select
        *,
        row_number() over (
            partition by unique_id
            order by ingested_at desc
        ) as _id_rn
    from stg
),

/* ── Dedup level 2: by artemis_metric ──
   Different labels can map to the same artemis_metric (e.g. gaap_gross_margin,
   gross_margin_gaap, non_gaap_gross_margin all → gross_margin).
   When artemis_metric is not null, dedupe by it. EDGAR wins, then larger abs value.
   Rows without an artemis_metric are kept as-is (unique partition per row). */
deduped_by_artemis as (
    select
        *,
        label as _label,
        artemis_metric as _artemis_metric,
        row_number() over (
            partition by ticker, coalesce(artemis_metric, label || '::' || unique_id), fiscal_year, fiscal_period
            order by
                case when source_system != 'ir_extract' then 0 else 1 end,
                abs(value) desc,
                ingested_at desc
        ) as _artemis_rn
    from deduped_by_id
    where _id_rn = 1
),

/* ── Sign heuristic ──
   Normalizes the sign of values across sources for the same metric.
   Priority: EDGAR majority sign > overall majority sign > original sign. */
edgar_signs as (
    select
        ticker,
        _label,
        sign(value) as edgar_sign
    from deduped_by_artemis
    where _artemis_rn = 1
      and source_system != 'ir_extract'
      and value != 0
    group by ticker, _label, sign(value)
    qualify row_number() over (
        partition by ticker, _label
        order by count(*) desc
    ) = 1
),

majority_signs as (
    select
        ticker,
        _label,
        sign(value) as majority_sign
    from deduped_by_artemis
    where _artemis_rn = 1
      and value != 0
    group by ticker, _label, sign(value)
    qualify row_number() over (
        partition by ticker, _label
        order by count(*) desc
    ) = 1
),

/* ── Unit heuristic ──
   Normalizes units across sources for the same metric.
   Priority: EDGAR majority unit > overall majority unit > original unit. */
edgar_units as (
    select
        ticker,
        _label,
        unit as edgar_unit
    from deduped_by_artemis
    where _artemis_rn = 1
      and source_system != 'ir_extract'
      and unit is not null
    group by ticker, _label, unit
    qualify row_number() over (
        partition by ticker, _label
        order by count(*) desc
    ) = 1
),

majority_units as (
    select
        ticker,
        _label,
        unit as majority_unit
    from deduped_by_artemis
    where _artemis_rn = 1
      and unit is not null
    group by ticker, _label, unit
    qualify row_number() over (
        partition by ticker, _label
        order by count(*) desc
    ) = 1
)

/* ── Final SELECT ──
   Applies canonical period dates, sign/unit heuristics, and filters junk data. */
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
    d._artemis_metric as artemis_metric,
    d._label as label,
    case
        when d.value = 0 then 0
        else abs(d.value) * coalesce(es.edgar_sign, ms.majority_sign, sign(d.value))
    end as value,
    coalesce(eu.edgar_unit, mu.majority_unit, d.unit) as unit,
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
    d.ingested_at,
    case
        when d.period_end_date is null
            and d.fiscal_year || d.fiscal_period = max(d.fiscal_year || d.fiscal_period)
                over (partition by d.ticker)
            then 'outlook'
        else 'actual'
    end as value_type
from deduped_by_artemis d
left join dim_companies dc
    on d.ticker = dc.ticker
left join edgar_signs es
    on d.ticker = es.ticker
    and d._label = es._label
left join majority_signs ms
    on d.ticker = ms.ticker
    and d._label = ms._label
left join edgar_units eu
    on d.ticker = eu.ticker
    and d._label = eu._label
left join majority_units mu
    on d.ticker = mu.ticker
    and d._label = mu._label
where d._artemis_rn = 1
{# Junk data filter: exclude quarterly metrics with annual-length dates
   when the fiscal year has very few quarterly metrics. #}
qualify not (
    d.fiscal_period like 'Q%'
    and datediff('day', d.period_start_date, d.period_end_date) > 200
    and count(case when d.fiscal_period like 'Q%' then 1 end) over (
        partition by d.ticker, d.fiscal_year
    ) < 5
)
