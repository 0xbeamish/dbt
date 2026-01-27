{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        database="RAW",
        snowflake_warehouse="EQUITIES_S",
        schema="ARTEMIS"
    )
}}

/*
    RAW layer: Artemis Extracted Financial Metrics

    Reads from DLT landing and creates a typed tabular format.
    Minimal transformation - just type casting and column selection.

    Source: DLT_LANDING.raw_financial_extraction.financial_metrics
*/

select
    -- Primary Key
    unique_id,

    -- Company identification
    company_name,
    upper(ticker) as ticker,

    -- Document info
    document_name,
    document_type,

    -- Metric identification
    metric_type,
    metric_name_raw,

    -- Values (keep original scale, no transformation)
    -- Using TRY_CAST to handle invalid values gracefully
    try_cast(value as float) as value,
    value_unit,
    scale,

    -- Period info
    period_type,
    try_cast(fiscal_year as int) as fiscal_year,
    try_cast(fiscal_quarter as int) as fiscal_quarter,
    try_cast(calendar_year as int) as calendar_year,
    try_cast(calendar_quarter as int) as calendar_quarter,

    -- Source tracking
    try_cast(source_page as int) as source_page,
    verbatim_text,

    -- Quality indicators
    try_cast(extraction_confidence as float) as extraction_confidence,
    try_cast(is_guidance as boolean) as is_guidance,
    try_cast(has_reconciliation as boolean) as has_reconciliation,

    -- Metadata
    try_cast(extraction_timestamp as timestamp) as extraction_timestamp,
    current_timestamp() as _loaded_at

from {{ source('DLT_FINANCIAL_EXTRACTION', 'financial_metrics') }}

{% if is_incremental() %}
-- Use max timestamp from target table to avoid missing data after downtime
where extraction_timestamp > coalesce(
    (select max(extraction_timestamp) from {{ this }}),
    dateadd(day, -{{ var('lookback_days', 7) }}, current_date())
)
{% endif %}
