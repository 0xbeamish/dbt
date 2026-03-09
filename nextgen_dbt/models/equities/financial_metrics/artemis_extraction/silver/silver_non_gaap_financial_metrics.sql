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

    Reads from DLT_LANDING.metric_standardization.metric_identities,
    deduplicates on metric_id, applies scale factors, and maps to the
    32-column schema matching SILVER.SEC_EDGAR.SILVER_SEC_XBRL_FILINGS
    for cross-source compatibility.

    XBRL-specific columns are NULLed. SOURCE_SYSTEM = 'ir_extract'.
*/

with source as (
    select
        *,
        row_number() over (
            partition by metric_id
            order by standardized_at desc, _dlt_load_id desc
        ) as _dedup_rn
    from {{ source('DLT_METRIC_STANDARDIZATION', 'metric_identities') }}
),

deduped_source as (
    select * from source
    where _dedup_rn = 1
),

scaled as (
    select
        metric_id,
        company_name,
        upper(ticker) as ticker,
        metric_name_raw,
        metric_name_normalized,
        metric_class,
        description,
        value::float as value,
        scale,
        currency,

        -- Computed absolute value: apply scale factor
        case
            when lower(scale) in ('percentage', 'percent')
                then value::float / 100.0
            when lower(scale) in ('basis_points', 'bps')
                then value::float / 10000.0
            when lower(scale) in ('ratio', 'per_share', 'per share')
                then value::float
            when lower(scale) in ('billions', 'billion')
                then value::float * 1e9
            when lower(scale) in ('millions', 'million')
                then value::float * 1e6
            when lower(scale) in ('thousands', 'thousand')
                then value::float * 1e3
            else value::float
        end as value_absolute,

        period_type,
        fiscal_year,
        fiscal_quarter,
        period_end_date,
        source_document,
        source_page,
        document_published,
        standardized_at

    from deduped_source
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
        period_end_date,
        null::date as filing_date,
        document_published as report_date,

        -- Metric identification
        null::varchar as concept,
        metric_name_normalized as concept_name,
        metric_name_normalized as label,
        metric_name_raw as terse_label,

        -- Value (normalized to absolute)
        value_absolute as value,
        coalesce(nullif(trim(currency), ''), 'USD') as currency,

        -- Statement classification
        null::varchar as statement_type,
        description as statement_description,
        source_page::float as presentation_order,
        null::varchar as parent_concept,
        null::varchar as balance,

        -- Flags
        metric_class = 'gaap' as is_gaap,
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
        standardized_at as ingested_at

    from scaled
)

/*
    Dedup: multiple extractions can produce the same metric for the same period.
    Keep one row per normalized metric name + ticker + fiscal_year + fiscal_period.
    Prefer rows with more complete fiscal info.
*/
select * from mapped
qualify row_number() over (
    partition by
        ticker,
        {{ normalize_concept_name('concept_name') }},
        fiscal_year,
        fiscal_period
    order by
        case when period_end_date is not null then 0 else 1 end,
        case when report_date is not null then 0 else 1 end,
        ingested_at desc
) = 1
