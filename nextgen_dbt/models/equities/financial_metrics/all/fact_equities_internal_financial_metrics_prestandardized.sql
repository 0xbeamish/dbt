{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="unique_id",
        merge_exclude_columns=["label"],
        on_schema_change="append_new_columns",
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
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
        numeric_value as value,
        display_value,
        is_numeric,
        unit_ref as currency,
        unit_ref,
        period_type,
        period_instant,
        decimals,
        dimension_key,
        statement_type,
        null::varchar as statement_description,
        null::float as presentation_order,
        null::varchar as parent_concept,
        null::varchar as balance,
        null::boolean as is_gaap,
        null::boolean as is_derived,
        null::boolean as is_amendment,
        'edgar_' || form_type as form_type,
        primary_document_url,
        null::varchar as xbrl_instance_url,
        html_anchor_id,
        source_line,
        'sec_edgar' as source_system,
        ingested_at,
        null::varchar as source_document,
        dimensions,
        is_nil
    from {{ ref('silver_facts_final') }}
    where label is not null
),

/*
    Canonical period dates per (ticker, fiscal_year, fiscal_period).
    Prefers durations closest to ~95 days for quarters, ~365 days for annual.
    Excludes point-in-time rows (period_type = 'instant').
*/
xbrl_periods_raw as (
    select
        ticker,
        fiscal_year,
        fiscal_period,
        period_start_date,
        period_end_date
    from xbrl
    where period_type = 'duration'
      and period_start_date is not null
      and period_end_date is not null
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
        null::float as display_value,
        ir.currency,
        null::varchar as unit_ref,
        null::timestamp_tz as period_instant,
        null::text as decimals,
        null::varchar as dimension_key,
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
        ir.ingested_at,
        ir.source_document,
        null::variant as dimensions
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
        ir.display_value,
        ir.currency,
        ir.unit_ref,
        ir.period_instant,
        ir.decimals,
        ir.dimension_key,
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
        ir.ingested_at,
        ir.source_document,
        ir.dimensions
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
    Fix point-in-time XBRL dates: balance sheet items report period_type = 'instant'.
    Replace these with the canonical period dates so all metrics in a quarter share
    the same date range.
*/
xbrl_dated as (
    select
        x.unique_id,
        x.accession_number,
        x.cik,
        x.ticker,
        x.company_name,
        x.fiscal_year,
        x.fiscal_period,
        case
            when x.period_type = 'instant'
            then coalesce(xp.period_start_date, x.period_start_date)
            else coalesce(x.period_start_date, xp.period_start_date)
        end as period_start_date,
        case
            when x.period_type = 'instant'
            then coalesce(xp.period_end_date, x.period_end_date)
            else coalesce(x.period_end_date, xp.period_end_date)
        end as period_end_date,
        x.filing_date,
        x.report_date,
        x.concept,
        x.concept_name,
        x.label,
        x.value,
        x.display_value,
        x.is_numeric,
        x.currency,
        x.unit_ref,
        x.period_type,
        x.period_instant,
        x.decimals,
        x.dimension_key,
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
        x.ingested_at,
        x.source_document,
        x.dimensions,
        x.is_nil
    from xbrl x
    left join xbrl_periods xp
        on x.ticker = xp.ticker
        and x.fiscal_year = xp.fiscal_year
        and x.fiscal_period = xp.fiscal_period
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
    {# Strip period/qualifier suffixes from label before PascalCase conversion.
       Removes: _q1-q4, _fy2024, _2024, _ttm, _ytd, _guidance, _estimate, _high_end, etc.
       First normalizes label to lowercase_with_underscores (IR extract labels use spaces),
       then strips suffixes, then converts to PascalCase.
       This ensures concept_dimension is stable across quarters for IR extract rows. #}
    {%- set norm_label -%}
    REGEXP_REPLACE(REGEXP_REPLACE(LOWER(label), '[^a-z0-9]+', '_'), '^_|_$', '')
    {%- endset -%}
    {%- set clean_label -%}
    TRIM(REGEXP_REPLACE(
      REGEXP_REPLACE(
        REGEXP_REPLACE(
          REGEXP_REPLACE({{ norm_label }},
            '_(fy_?[0-9]{4}_q[0-9]|q[0-9]_fy_?[0-9]{4}|[0-9]{4}_q[0-9]|q[0-9]_[0-9]{4}|[12]h_?[0-9]{4}|fy_?[0-9]{4}|q[0-9]|[0-9]{4}|h[12]|ytd|ttm)', ''),
          '_(guidance|estimate|forecast|outlook|projected|actual)', ''),
        '_(high_end|low_end|midpoint|upper_end|lower_end)', ''),
      '__+', '_'), '_')
    {%- endset -%}
    {%- set pascal_label -%}
    REPLACE(INITCAP(REPLACE({{ clean_label }}, '_', ' ')), ' ', '')
    {%- endset -%}
    CASE WHEN concept IS NULL AND label IS NOT NULL
         THEN 'non-gaap:' || {{ pascal_label }}
         ELSE concept
    END as concept,
    CASE
        WHEN dimensions IS NOT NULL AND ARRAY_SIZE(dimensions) > 0 THEN
            COALESCE(concept, 'non-gaap:' || {{ pascal_label }})
            || '|' || COALESCE(
                dimensions[0]:member_label::varchar,
                dimensions[0]:member_name::varchar,
                dimensions[0]:member::varchar,
                dimensions[0]:axis_name::varchar,
                ''
            )
        ELSE
            COALESCE(concept, CASE WHEN label IS NOT NULL THEN 'non-gaap:' || {{ pascal_label }} END)
    END as concept_dimension,
    label,
    value,
    display_value,
    is_numeric,
    currency as unit,
    unit_ref,
    period_type,
    period_instant,
    decimals,
    dimension_key,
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
    source_document,
    dimensions,
    is_nil
from xbrl_dated

union all

select
    unique_id,
    accession_number,
    null::varchar as cik,
    ticker,
    null::varchar as company_name,
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    filing_date,
    report_date,
    CASE WHEN concept IS NULL AND label IS NOT NULL
         THEN 'non-gaap:' || {{ pascal_label }}
         ELSE concept
    END as concept,
    CASE
        WHEN dimensions IS NOT NULL AND ARRAY_SIZE(dimensions) > 0 THEN
            COALESCE(concept, 'non-gaap:' || {{ pascal_label }})
            || '|' || COALESCE(
                dimensions[0]:member_label::varchar,
                dimensions[0]:member_name::varchar,
                dimensions[0]:member::varchar,
                dimensions[0]:axis_name::varchar,
                ''
            )
        ELSE
            COALESCE(concept, CASE WHEN label IS NOT NULL THEN 'non-gaap:' || {{ pascal_label }} END)
    END as concept_dimension,
    label,
    value,
    display_value,
    null::boolean as is_numeric,
    currency as unit,
    unit_ref,
    null::varchar as period_type,
    period_instant,
    decimals,
    dimension_key,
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
    source_document,
    dimensions,
    null::boolean as is_nil
from ir_extract_upgraded

union all

select
    unique_id,
    accession_number,
    null::varchar as cik,
    ticker,
    company_name,
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    filing_date,
    report_date,
    CASE WHEN concept IS NULL AND label IS NOT NULL
         THEN 'non-gaap:' || {{ pascal_label }}
         ELSE concept
    END as concept,
    CASE WHEN concept IS NULL AND label IS NOT NULL
         THEN 'non-gaap:' || {{ pascal_label }}
         ELSE concept
    END as concept_dimension,
    label,
    value,
    null::float as display_value,
    null::boolean as is_numeric,
    currency as unit,
    null::varchar as unit_ref,
    null::varchar as period_type,
    null::timestamp_tz as period_instant,
    null::text as decimals,
    null::varchar as dimension_key,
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
    null::varchar as source_document,
    null::variant as dimensions,
    null::boolean as is_nil
from {{ ref('gold_private_company_financial_metrics') }}
