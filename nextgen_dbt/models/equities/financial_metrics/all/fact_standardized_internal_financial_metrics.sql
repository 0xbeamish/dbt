{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="unique_id",
        merge_exclude_columns=["artemis_metric", "label"],
        on_schema_change="append_new_columns",
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="EQUITIES",
        tags=["nextgen_equities"]
    )
}}

/*
    Staging table: combined XBRL + IR extract data before standardization.

    Combines two sources with period date canonicalization and value scaling,
    but NO label mapping, dedup, or heuristics. The Modal standardization
    pipeline reads this table, writes mappings to INTERNAL_EQUITY_DATA_MAPPINGS,
    and then fact_equities_internal_financial_metrics applies all processing.
*/

with xbrl as (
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

/*
    Canonical period dates per (ticker, fiscal_year, fiscal_period).
    Prefers durations closest to ~95 days for quarters, ~365 days for annual.
    Excludes point-in-time rows (start = end).
*/
xbrl_periods_raw as (
    select
        ticker,
        fiscal_year,
        fiscal_period,
        period_start_date,
        period_end_date
    from xbrl
    where period_start_date is not null
      and period_end_date is not null
      and period_start_date != period_end_date
    qualify row_number() over (
        partition by ticker, fiscal_year, fiscal_period
        order by
            case
                when fiscal_period like 'Q%'
                    then abs(datediff('day', period_start_date, period_end_date) - 95)
                else abs(datediff('day', period_start_date, period_end_date) - 365)
            end asc,
            filing_date desc
    ) = 1
),

/*
    Q4 interpolation: 10-K filings often only have annual-length durations for Q4.
    When Q4 is >200 days, derive quarterly dates from neighboring periods:
      start = Q3 end date (same fiscal year)
      end   = Q1 start date (next fiscal year)
    Falls back to original dates if the neighbor doesn't exist.
*/
xbrl_periods as (
    select
        p.ticker,
        p.fiscal_year,
        p.fiscal_period,
        case
            when p.fiscal_period = 'Q4'
                and datediff('day', p.period_start_date, p.period_end_date) > 200
                and q3.period_end_date is not null
                then q3.period_end_date
            else p.period_start_date
        end as period_start_date,
        case
            when p.fiscal_period = 'Q4'
                and datediff('day', p.period_start_date, p.period_end_date) > 200
                and next_q1.period_start_date is not null
                then next_q1.period_start_date
            else p.period_end_date
        end as period_end_date
    from xbrl_periods_raw p
    left join xbrl_periods_raw q3
        on p.ticker = q3.ticker
        and p.fiscal_year = q3.fiscal_year
        and q3.fiscal_period = 'Q3'
    left join xbrl_periods_raw next_q1
        on p.ticker = next_q1.ticker
        and p.fiscal_year + 1 = next_q1.fiscal_year
        and next_q1.fiscal_period = 'Q1'
),

ir_extract as (
    select
        ir.unique_id,
        ir.accession_number,
        ir.ticker,
        ir.fiscal_year,
        ir.fiscal_period,
        coalesce(xp.period_start_date, prev_q.period_end_date) as period_start_date,
        coalesce(xp.period_end_date, next_q.period_start_date) as period_end_date,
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
    left join xbrl_periods prev_q
        on ir.ticker = prev_q.ticker
        and prev_q.fiscal_year = case when ir.fiscal_period = 'Q1' then ir.fiscal_year - 1 else ir.fiscal_year end
        and prev_q.fiscal_period = case
            when ir.fiscal_period = 'Q1' then 'Q4'
            when ir.fiscal_period = 'Q2' then 'Q1'
            when ir.fiscal_period = 'Q3' then 'Q2'
            when ir.fiscal_period = 'Q4' then 'Q3'
        end
    left join xbrl_periods next_q
        on ir.ticker = next_q.ticker
        and next_q.fiscal_year = case when ir.fiscal_period = 'Q4' then ir.fiscal_year + 1 else ir.fiscal_year end
        and next_q.fiscal_period = case
            when ir.fiscal_period = 'Q1' then 'Q2'
            when ir.fiscal_period = 'Q2' then 'Q3'
            when ir.fiscal_period = 'Q3' then 'Q4'
            when ir.fiscal_period = 'Q4' then 'Q1'
        end
),

/*
    Value scaling: try common scale factors (1x, 1K, 1M, 1B) when matching IR
    extract values to XBRL. Picks the scale factor that brings the IR value
    within 5% of the XBRL value, preferring exact matches and smaller factors.
*/
scale_factors as (
    select column1 as factor
    from (values (1), (1000), (1000000), (1000000000))
),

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
        coalesce(xb.value, ir.value * sf.factor) as value,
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
    cross join scale_factors sf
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
        and abs(abs(ir.value * sf.factor) - abs(xb.value)) / abs(xb.value) <= 0.05
    qualify row_number() over (
        partition by ir.unique_id
        order by
            abs(abs(ir.value * sf.factor) - abs(xb.value)) asc nulls last,
            sf.factor asc
    ) = 1
),

/*
    Fix point-in-time XBRL dates: balance sheet items report start = end (instant).
    Replace these with the canonical period dates so all metrics in a quarter share
    the same date range.
*/
xbrl_dated as (
    select
        x.unique_id,
        x.accession_number,
        x.ticker,
        x.fiscal_year,
        x.fiscal_period,
        case
            when x.period_start_date = x.period_end_date
            then coalesce(xp.period_start_date, x.period_start_date)
            else x.period_start_date
        end as period_start_date,
        case
            when x.period_start_date = x.period_end_date
            then coalesce(xp.period_end_date, x.period_end_date)
            else x.period_end_date
        end as period_end_date,
        x.filing_date,
        x.report_date,
        x.concept,
        x.concept_name,
        x.label,
        x.value,
        x.currency,
        x.statement_type,
        x.statement_description,
        x.presentation_order,
        x.parent_concept,
        x.balance,
        x.is_gaap,
        x.is_derived,
        x.is_amendment,
        x.form_type,
        x.primary_document_url,
        x.xbrl_instance_url,
        x.html_anchor_id,
        x.source_line,
        x.source_system,
        x.ingested_at
    from xbrl x
    left join xbrl_periods xp
        on x.ticker = xp.ticker
        and x.fiscal_year = xp.fiscal_year
        and x.fiscal_period = xp.fiscal_period
)

select
    unique_id,
    accession_number,
    null::integer as cik,
    ticker,
    null::varchar as company_name,
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    filing_date,
    report_date,
    concept,
    null::varchar as artemis_metric,
    label,
    value,
    currency as unit,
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
    null::varchar as source_section,
    source_system,
    ingested_at,
    concept_name,
    {{ normalize_concept_name('concept_name') }} as norm_concept_name
from xbrl_dated

union all

select
    unique_id,
    accession_number,
    null::integer as cik,
    ticker,
    null::varchar as company_name,
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    filing_date,
    report_date,
    concept,
    null::varchar as artemis_metric,
    label,
    value,
    currency as unit,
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
    null::varchar as source_section,
    source_system,
    ingested_at,
    concept_name,
    {{ normalize_concept_name('concept_name') }} as norm_concept_name
from ir_extract_upgraded

union all

select
    unique_id,
    accession_number,
    null::integer as cik,
    ticker,
    company_name,
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    filing_date,
    report_date,
    concept,
    null::varchar as artemis_metric,
    label,
    value,
    currency as unit,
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
    null as source_line,
    source_line as source_section,
    source_system,
    ingested_at,
    concept_name,
    {{ normalize_concept_name('concept_name') }} as norm_concept_name
from {{ ref('gold_private_company_financial_metrics') }}
