{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

/*
    Unified internal financial data: XBRL + IR extractions + private company.

    Joins the prestandardized table to dim_equity_metric_mappings
    on concept_dimension = original_metric_name to resolve artemis_metric.
    Only rows with a mapping are included (unmapped rows are dropped).

    ── Processing steps ──

    Dedup (2 levels):
    1. By unique_id — removes exact duplicates, keeps most recently ingested.
    2. By (ticker, artemis_metric, fiscal_year, fiscal_period) — after label mapping,
       dedupes rows that map to the same canonical metric. EDGAR always wins;
       consolidated preferred over segment. Rows without an artemis_metric are dropped.

    Unit heuristic:
    - Same logic as sign: prefer EDGAR's most common unit, else overall majority.

    Junk data filter:
    - Excludes quarterly metrics where period dates are still annual-length (>200 days)
      and the fiscal year has fewer than 5 quarterly metrics.

    Sources: GOLD.EQUITIES.FACT_EQUITIES_INTERNAL_FINANCIAL_METRICS_PRESTANDARDIZED
             GOLD.EQUITIES.DIM_EQUITY_METRIC_MAPPINGS
*/

with dim_companies as (
    select
        ticker,
        cik,
        company_name
    from {{ ref('dim_equity_companies') }}
    where price_only is null
),

/* ── artemis: auto-mapping ──
   Concepts prefixed with 'artemis:' come from silver_artemis_calculations
   (derived metrics like EBITDA, GrossMargin, FCF). They don't need
   LLM-based mapping since the concept name IS the canonical metric.
   When concept_dimension starts with 'artemis:', the artemis_metric is
   auto-derived by stripping the prefix and converting PascalCase to
   snake_case (e.g., artemis:EBITDA → ebitda, artemis:GrossMargin →
   gross_margin). This only fires when dim_equity_metric_mappings has
   no explicit mapping (COALESCE fallback). */
stg as (
    select
        p.*,
        coalesce(
            m.metric_key,
            case when p.concept_dimension like 'artemis:%'
                 then lower(regexp_replace(split_part(p.concept_dimension, ':', 2), '([a-z])([A-Z])', '\\1_\\2'))
            end
        ) as artemis_metric
    from {{ ref('fact_equities_internal_financial_metrics_prestandardized') }} p
    left join {{ ref('dim_equity_metric_mappings') }} m
        on p.concept_dimension = m.original_metric_name
        and (m.ticker is null or m.ticker = p.ticker)
    where p.value is not null
      and p.fiscal_period != 'OTHER'
      and (p.concept is null or p.concept not ilike 'dei:%' or p.concept ilike 'dei:EntityCommonStockSharesOutstanding')
      and coalesce(
          m.metric_key,
          case when p.concept_dimension like 'artemis:%'
               then lower(regexp_replace(split_part(p.concept_dimension, ':', 2), '([a-z])([A-Z])', '\\1_\\2'))
          end
      ) is not null
),

/* ── Label-based artemis_metric overrides ──
   Seed file allows manual reassignment of artemis_metric by (label, ticker).
   Takes priority over whatever the Modal pipeline assigned. */
label_overrides as (
    select
        metric_label,
        new_artemis_metric,
        ticker
    from {{ ref('metric_label_override_seed') }}
),

stg_overridden as (
    select
        s.* exclude (artemis_metric),
        coalesce(lo.new_artemis_metric, s.artemis_metric) as artemis_metric
    from stg s
    left join label_overrides lo
        on s.label = lo.metric_label
        and s.ticker = lo.ticker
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
    from stg_overridden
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
    from stg_overridden
),

/* ── Dedup level 2: by artemis_metric ──
   Different labels can map to the same artemis_metric (e.g. gaap_gross_margin,
   gross_margin_gaap, non_gaap_gross_margin all → gross_margin).
   When artemis_metric is not null, dedupe by it. EDGAR wins;
   then prefer consolidated values (no XBRL dimensions) over segment/component
   values; then most recently ingested wins.
   Rows without an artemis_metric are kept as-is (unique partition per row). */
deduped_by_artemis as (
    select
        d.*,
        d.label as _label,
        d.artemis_metric as _artemis_metric,
        row_number() over (
            partition by d.ticker, coalesce(d.artemis_metric, d.label || '::' || d.unique_id), d.fiscal_year, d.fiscal_period
            order by
                case
                    when d.source_system != 'ir_extract' and d.form_type not ilike '%8-K%' then 0  {# periodic EDGAR (10-K/10-Q) first #}
                    when d.source_system != 'ir_extract' and d.form_type ilike '%8-K%' then 1   {# 8-K second #}
                    else 2                                                                       {# ir_extract last #}
                end,
                case when d.dimensions is null then 0 else 1 end,                   {# prefer consolidated over segment/component #}
                case
                    when d.concept = 'us-gaap:NetIncomeLoss' then 0
                    when d.concept = 'us-gaap:ProfitLoss' then 1                    {# prefer parent-only net income over consolidated (which includes noncontrolling interest) #}
                    when d.concept = 'us-gaap:CommonStockDividendsPerShareDeclared' then 0
                    when d.concept = 'us-gaap:PreferredStockDividendsPerShareDeclared' then 1  {# prefer common stock dividends over preferred stock dividends #}
                    when d.concept = 'us-gaap:LongTermDebtNoncurrent' then 0
                    when d.concept = 'us-gaap:DebtInstrumentCarryingAmount' then 1  {# prefer balance sheet noncurrent debt over footnote face/par value #}
                    when d.concept = 'us-gaap:AccruedLiabilitiesCurrent' then 0
                    when d.concept ilike '%IncreaseDecrease%AccruedLiabilities%' then 1  {# prefer balance sheet balance over cash flow change amount #}
                    else 0
                end,
                d.ingested_at desc                                                  {# most recent filing wins #}
        ) as _artemis_rn
    from deduped_by_id d
    where d._id_rn = 1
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
),

/* ── Concept arrays: aggregate ALL concept-dimension pairs per metric group
   BEFORE the dedup filter, so the array captures every variant (not just the winner).
   DISTINCT is on the full OBJECT — two rows with same concept but different decimals
   or display_value produce separate array entries (intentional: preserves XBRL detail). ── */
concept_arrays as (
    select
        ticker,
        coalesce(artemis_metric, concept_dimension) as _group_key,
        fiscal_year,
        fiscal_period,
        ARRAY_AGG(OBJECT_CONSTRUCT(
            'concept', concept,
            'label', label,
            'dimensions', dimensions,
            'numeric_value', value,
            'display_value', display_value,
            'period_instant', period_instant,
            'decimals', decimals,
            'unit_ref', unit_ref,
            'dimension_key', dimension_key,
            'statement_type', statement_type,
            'is_nil', is_nil
        )) as xbrl_concept_dimensions
    from deduped_by_id
    where _id_rn = 1
    group by ticker, _group_key, fiscal_year, fiscal_period
),

{# ── Canonical unit from dim_equity_metrics (highest priority, from metric_units pipeline) ── #}
dim_metric_units as (
    select distinct metric_key, unit as dim_unit
    from {{ ref('dim_equity_metrics') }}
    where unit is not null
      and ticker is null
)

/* ── Final SELECT ──
   Applies unit heuristic, company enrichment, and filters junk data.
   Unit priority: dim_equity_metrics > EDGAR majority > overall majority > original. */
select
    d.unique_id,
    d.accession_number,
    lpad(coalesce(d.cik, cast(dc.cik as varchar)), 10, '0') as cik,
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
    d.value,
    dmu.dim_unit as unit,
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
    d.source_section,
    d.source_document,
    d.source_system,
    d.ingested_at,
    ca.xbrl_concept_dimensions
from deduped_by_artemis d
left join period_dates pd
    on d.ticker = pd.ticker
    and d.fiscal_year = pd.fiscal_year
    and d.fiscal_period = pd.fiscal_period
left join dim_companies dc
    on d.ticker = dc.ticker
left join edgar_units eu
    on d.ticker = eu.ticker
    and d._label = eu._label
left join majority_units mu
    on d.ticker = mu.ticker
    and d._label = mu._label
left join dim_metric_units dmu
    on d._artemis_metric = dmu.metric_key
left join concept_arrays ca
    on d.ticker = ca.ticker
    and coalesce(d._artemis_metric, d.concept_dimension) = ca._group_key
    and d.fiscal_year = ca.fiscal_year
    and d.fiscal_period = ca.fiscal_period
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
