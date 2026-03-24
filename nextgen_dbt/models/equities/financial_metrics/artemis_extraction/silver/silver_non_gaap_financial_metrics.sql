{{
    config(
        materialized="table",
        cluster_by=["ticker", "fiscal_year"],
        database="SILVER",
        snowflake_warehouse="EQUITIES_S",
        schema="NON_GAAP",
        tags=["nextgen_equities"]
    )
}}

/*
    SILVER layer: Non-GAAP Financial Metrics

    Reads directly from DLT_LANDING.raw_financial_extraction.financial_metrics,
    deduplicates per ticker on latest extraction date, applies scale factors,
    and maps to the 32-column schema matching SILVER.SEC_EDGAR.SILVER_SEC_XBRL_FILINGS
    for cross-source compatibility.

    XBRL-specific columns are NULLed. SOURCE_SYSTEM = 'ir_extract'.
*/

with latest_dates as (
    select ticker, document_name, max(extraction_timestamp::date) as latest_date
    from {{ source('DLT_FINANCIAL_EXTRACTION', 'financial_metrics') }}
    where ticker not in ('UNKNOWN', 'Unknown')
      and ticker not like 'EQ-%'
      and source_pipeline = 'financial_metric_extractor'
    group by ticker, document_name
),

source_raw as (
    select m.*
    from {{ source('DLT_FINANCIAL_EXTRACTION', 'financial_metrics') }} m
    join latest_dates ld
        on m.ticker = ld.ticker
        and m.document_name = ld.document_name
        and m.extraction_timestamp::date = ld.latest_date
    where m.ticker not in ('UNKNOWN', 'Unknown')
      and m.ticker not like 'EQ-%'
      and m.source_pipeline = 'financial_metric_extractor'
),

{# For duplicate extractions of the same metric+value+document+page,
   pick the scale that the majority of extractions agree on.
   Look across ALL extraction dates, not just the latest. #}
majority_scales as (
    select
        metric_name_raw,
        value,
        document_name,
        source_page,
        scale as majority_scale
    from {{ source('DLT_FINANCIAL_EXTRACTION', 'financial_metrics') }}
    where ticker not in ('UNKNOWN', 'Unknown')
      and ticker not like 'EQ-%'
      and source_pipeline = 'financial_metric_extractor'
    group by metric_name_raw, value, document_name, source_page, scale
    qualify row_number() over (
        partition by metric_name_raw, value, document_name, source_page
        order by count(*) desc, max(extraction_timestamp) desc
    ) = 1
),

source as (
    select
        s.*,
        ms.majority_scale as _majority_scale
    from source_raw s
    join majority_scales ms
        on s.metric_name_raw = ms.metric_name_raw
        and s.value = ms.value
        and s.document_name = ms.document_name
        and s.source_page = ms.source_page
    qualify row_number() over (
        partition by s.metric_name_raw, s.value, s.document_name, s.source_page
        order by s.extraction_timestamp desc
    ) = 1
),

scaled as (
    select
        md5(ticker || '|' || metric_name_raw || '|' || coalesce(fiscal_year::varchar, '') || '|' || coalesce(fiscal_quarter::varchar, '') || '|' || coalesce(value, '')) as metric_id,
        company_name,
        upper(ticker) as ticker,
        metric_name_raw,
        try_cast(value as float) as value,
        scale,
        value_unit,

        -- Computed absolute value: apply scale factor
        case
            when lower(_majority_scale) in ('percentage', 'percent')
                then try_cast(value as float) / 100.0
            when lower(_majority_scale) in ('basis_points', 'bps')
                then try_cast(value as float) / 10000.0
            when lower(_majority_scale) in ('ratio', 'per_share', 'per share')
                then try_cast(value as float)
            when lower(_majority_scale) in ('billions', 'billion')
                then try_cast(value as float) * 1e9
            when lower(_majority_scale) in ('millions', 'million')
                then try_cast(value as float) * 1e6
            when lower(_majority_scale) in ('thousands', 'thousand')
                then try_cast(value as float) * 1e3
            else try_cast(value as float)
        end as value_absolute,

        period_type,
        fiscal_year,
        fiscal_quarter,
        document_name,
        source_page,
        extraction_timestamp

    from source
    where try_cast(value as float) is not null
      and fiscal_year is not null
      and fiscal_quarter is not null
),

mapped as (
    select
        -- Primary key
        metric_id as unique_id,

        -- XBRL-specific (NULL for IR extractions)
        null::varchar as accession_number,
        null::integer as cik,

        -- Company identification
        ticker,
        company_name,

        -- Period
        fiscal_year,
        case
            when fiscal_quarter between 1 and 4 then 'Q' || fiscal_quarter::varchar
            when fiscal_quarter is null and period_type in ('annual', 'FY') then 'FY'
            when fiscal_quarter is null then null
            else 'FY'
        end as fiscal_period,
        null::date as period_start_date,
        null::date as period_end_date,
        null::date as filing_date,
        null::date as report_date,

        -- Metric identification
        null::varchar as concept,
        metric_name_raw as concept_name,
        metric_name_raw as label,

        -- Value (normalized to absolute)
        value_absolute as value,
        coalesce(nullif(trim(value_unit), ''), 'USD') as currency,

        -- Statement classification
        null::varchar as statement_type,
        null::varchar as statement_description,
        source_page::float as presentation_order,
        null::varchar as parent_concept,
        null::varchar as balance,

        -- Flags
        false as is_gaap,
        false as is_derived,
        false as is_amendment,

        -- Document info
        null::varchar as form_type,
        null::varchar as primary_document_url,
        null::varchar as xbrl_instance_url,
        null::varchar as html_anchor_id,

        -- Source tracking
        source_page as source_line,
        'ir_extract' as source_system,
        extraction_timestamp as ingested_at,
        document_name as source_document

    from scaled
),

/*
    Scaling majority heuristic: when the same metric (by ticker, fiscal_year, fiscal_period)
    has values that differ by 100x+, the majority (>60%) is likely correct and the outliers
    are mis-scaled. Rescale outliers to match the majority magnitude.
*/
value_buckets as (
    select
        ticker,
        {{ normalize_concept_name('concept_name') }} as norm_concept_name,
        fiscal_year,
        fiscal_period,
        value,
        floor(log(10, greatest(abs(value), 1))) as magnitude,
        count(*) over (
            partition by ticker, {{ normalize_concept_name('concept_name') }}, fiscal_year, fiscal_period,
                floor(log(10, greatest(abs(value), 1)))
        ) as bucket_count,
        count(*) over (
            partition by ticker, {{ normalize_concept_name('concept_name') }}, fiscal_year, fiscal_period
        ) as total_count
    from mapped
    where value != 0
),

majority_magnitude as (
    select distinct
        ticker,
        norm_concept_name,
        fiscal_year,
        fiscal_period,
        first_value(magnitude) over (
            partition by ticker, norm_concept_name, fiscal_year, fiscal_period
            order by bucket_count desc
        ) as majority_mag
    from value_buckets
    where bucket_count::float / total_count >= 0.6
),

rescaled as (
    select
        m.*,
        case
            when mm.majority_mag is not null
                and m.value != 0
                and abs(floor(log(10, greatest(abs(m.value), 1))) - mm.majority_mag) >= 2
                then m.value * power(10, mm.majority_mag - floor(log(10, greatest(abs(m.value), 1))))
            else m.value
        end as value_rescaled
    from mapped m
    left join majority_magnitude mm
        on m.ticker = mm.ticker
        and {{ normalize_concept_name('m.concept_name') }} = mm.norm_concept_name
        and m.fiscal_year = mm.fiscal_year
        and m.fiscal_period = mm.fiscal_period
)

/*
    Dedup: multiple extractions can produce the same metric for the same period.
    Keep one row per raw metric name + ticker + fiscal_year + fiscal_period.
    Prefer rows with more complete fiscal info.
*/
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
    value_rescaled as value,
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
    ingested_at,
    source_document
from rescaled
qualify row_number() over (
    partition by
        ticker,
        {{ normalize_concept_name('concept_name') }},
        fiscal_year,
        fiscal_period
    order by
        ingested_at desc
) = 1
