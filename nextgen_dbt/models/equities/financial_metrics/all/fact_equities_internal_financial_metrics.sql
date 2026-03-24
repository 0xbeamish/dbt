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
    Unified internal financial data: XBRL + IR extractions + private company.

    Reads from the Modal-standardized landing table, which contains
    XBRL + IR extract + private company data with artemis_metric mappings
    already applied.

    ── Processing steps ──

    Dedup (2 levels):
    1. By unique_id — removes exact duplicates, keeps most recently ingested.
    2. By (ticker, artemis_metric, fiscal_year, fiscal_period) — after label mapping,
       dedupes rows that map to the same canonical metric. EDGAR always wins; values
       that are >100x off the cross-period median are penalized so a correct alternative
       wins when available. Rows without an artemis_metric are kept as-is.

    Outlier correction:
    - Computes median(abs(value)) per (ticker, metric) across fiscal periods.
    - In dedup: values >100x off median are deprioritized.
    - Post-dedup: remaining outliers ~1000x or ~1000000x off median are auto-scaled.
    - is_outlier_corrected flag marks rows where auto-scaling was applied.

    Sign heuristic:
    - If EDGAR has the same metric, use the majority sign from EDGAR rows.
    - Otherwise, use the sign that appears most frequently across all sources.

    Unit heuristic:
    - Same logic as sign: prefer EDGAR's most common unit, else overall majority.

    Junk data filter:
    - Excludes quarterly metrics where period dates are still annual-length (>200 days)
      and the fiscal year has fewer than 5 quarterly metrics.

    Source: DLT_LANDING.METRIC_STANDARDIZATION.FINANCIAL_METRICS_POST_STANDARDIZATION
*/

with dim_companies as (
    select
        ticker,
        cik,
        company_name
    from {{ ref('dim_equity_companies') }}
    where price_only = false
),

stg as (
    select * from {{ source('DLT_METRIC_STANDARDIZATION', 'FINANCIAL_METRICS_POST_STANDARDIZATION') }}
    where value is not null
      and fiscal_period != 'OTHER'
      and (concept is null or concept not ilike 'dei:%')
),

/* ── Period date fallback ──
   For rows missing period dates, borrow from any other row in the same
   (ticker, fiscal_year, fiscal_period) that has dates. Picks the most common date pair. */
period_date_counts as (
    select
        ticker,
        fiscal_year,
        fiscal_period,
        period_start_date,
        period_end_date,
        count(*) as date_cnt
    from stg
    where period_start_date is not null
      and period_end_date is not null
    group by ticker, fiscal_year, fiscal_period, period_start_date, period_end_date
),

period_dates as (
    select
        ticker,
        fiscal_year,
        fiscal_period,
        period_start_date,
        period_end_date
    from period_date_counts
    qualify row_number() over (
        partition by ticker, fiscal_year, fiscal_period
        order by date_cnt desc
    ) = 1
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

/* ── Outlier detection: median value per (ticker, metric) across periods ──
   Used to penalize 1000x outliers in dedup and auto-correct remaining outliers.
   Median is robust to a few outlier values in the series. */
metric_medians as (
    select
        ticker,
        coalesce(artemis_metric, label) as metric_group,
        median(abs(value)) as median_value
    from deduped_by_id
    where _id_rn = 1
      and value != 0
    group by 1, 2
    having count(distinct fiscal_year || coalesce(fiscal_period, '')) >= 3
),

/* ── Dedup level 2: by artemis_metric ──
   Different labels can map to the same artemis_metric (e.g. gaap_gross_margin,
   gross_margin_gaap, non_gaap_gross_margin all → gross_margin).
   When artemis_metric is not null, dedupe by it. EDGAR wins; outlier values
   (>100x off median) are penalized; then larger abs value wins.
   Rows without an artemis_metric are kept as-is (unique partition per row). */
deduped_by_artemis as (
    select
        d.*,
        d.label as _label,
        d.artemis_metric as _artemis_metric,
        mm.median_value as _median_value,
        row_number() over (
            partition by d.ticker, coalesce(d.artemis_metric, d.label || '::' || d.unique_id), d.fiscal_year, d.fiscal_period
            order by
                case when d.source_system != 'ir_extract' then 0 else 1 end,
                case when mm.median_value > 0
                      and abs(d.value) / mm.median_value not between 0.01 and 100
                     then 1 else 0 end,
                abs(d.value) desc,
                d.ingested_at desc
        ) as _artemis_rn
    from deduped_by_id d
    left join metric_medians mm
        on d.ticker = mm.ticker
        and coalesce(d.artemis_metric, d.label) = mm.metric_group
    where d._id_rn = 1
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
   Applies sign/unit heuristics, company enrichment, value_type, and filters junk data. */
select
    d.unique_id,
    d.accession_number,
    coalesce(dc.cik, d.cik) as cik,
    d.ticker,
    coalesce(dc.company_name, d.company_name) as company_name,
    d.fiscal_year,
    d.fiscal_period,
    coalesce(d.period_start_date, pd.period_start_date)::date as period_start_date,
    coalesce(d.period_end_date, pd.period_end_date)::date as period_end_date,
    d.filing_date::date as filing_date,
    d.report_date::date as report_date,
    d.concept,
    d._artemis_metric as artemis_metric,
    d._label as label,
    {# Auto-correct outliers that are off by a power of 1000 (e.g. 1000x, 1Mx, 1Bx).
       Uses log base 1000 to find the nearest power-of-1000 correction factor.
       Only fires when the value is >100x off the cross-period median. #}
    case
        when d.value = 0 then 0
        when d._median_value > 0
             and abs(d.value) != 0
             and abs(log(10, abs(d.value) / d._median_value)) >= 2.5
        then abs(d.value)
             * pow(10, -3 * round(log(10, abs(d.value) / d._median_value) / 3))
             * coalesce(es.edgar_sign, ms.majority_sign, sign(d.value))
        else abs(d.value) * coalesce(es.edgar_sign, ms.majority_sign, sign(d.value))
    end as value,
    case
        when d.value != 0
             and d._median_value > 0
             and abs(log(10, abs(d.value) / d._median_value)) >= 2.5
        then true
        else false
    end as is_outlier_corrected,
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
    d.source_document,
    d.source_system,
    d.ingested_at,
    case
        when coalesce(d.period_end_date, pd.period_end_date) is null
            then 'outlook'
        else 'actual'
    end as value_type
from deduped_by_artemis d
left join period_dates pd
    on d.ticker = pd.ticker
    and d.fiscal_year = pd.fiscal_year
    and d.fiscal_period = pd.fiscal_period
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
