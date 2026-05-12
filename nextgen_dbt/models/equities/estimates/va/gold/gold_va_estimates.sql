{{
    config(
        materialized="view",
        database="GOLD",
        schema="VA",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly",
        snowflake_warehouse='EQUITIES_XS'
    )
}}

/*
    GOLD layer: Visible Alpha Consensus Estimates

    Production-grade view over Silver layer.
    Provides clean schema contract for downstream consumption.

    Data Sources:
    1. VA SD (VACONSENSUSSDLATEST) - Standardized consensus metrics
    2. VA CD (VACONSENSUSCDLATEST) - Company-specific consensus metrics

    Schema:
    - unique_id: Unique identifier for this estimate observation
    - cik: Company CIK (FK to company dimension)
    - fiscal_year, fiscal_period: The period being estimated
    - estimate_date: When this consensus snapshot was taken (revisiondate)
    - metric_standardized: VA parameter name as-is
    - currency, scale: Currency and display scale info
    - value_mean, value_median, value_high, value_low: Consensus values
    - num_analysts: Number of brokers contributing
    - std_dev: Standard deviation (analyst disagreement)
    - period_type: ANNUAL, QUARTERLY, SEMI_ANNUAL, CALENDAR_YEAR, LTM, NTM, STM, NTMU, STMU
    - data_source: Always 'visible_alpha'

    Source: silver_va_estimates
*/

select
    -- Primary Keys
    unique_id,
    cik,

    -- Time (The Target)
    fiscal_year,
    fiscal_period,

    -- Time (The Snapshot)
    estimate_date,
    days_to_report,

    -- The Metric
    metric_standardized,
    currency,
    scale,

    -- The Values
    value_mean,
    value_median,
    value_high,
    value_low,
    num_analysts,
    std_dev,

    -- Metadata
    period_type,
    data_source,
    is_final,

    -- Additional context
    spglobal_company_id,
    period_end_date,
    report_date,
    estimate_end_date,
    is_current,
    estimate_consensus_id,

    -- Metadata
    ingested_at,
    updated_at

from {{ ref('silver_va_estimates') }}
