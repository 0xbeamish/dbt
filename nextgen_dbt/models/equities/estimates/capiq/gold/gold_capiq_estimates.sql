{{
    config(
        materialized="view",
        database="GOLD",
        schema="CAPIQ",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly",
        snowflake_warehouse='EQUITIES_XS'
    )
}}

/*
    GOLD layer: S&P Global Capital IQ Consensus Estimates

    Production-grade view over Silver layer.
    Provides clean schema contract for downstream consumption.

    Schema:
    - unique_id: Unique identifier for this estimate observation
    - cik: Company CIK (FK to company dimension)
    - fiscal_year, fiscal_period: The period being estimated
    - estimate_date: When this consensus existed (snapshot date)
    - days_to_report: Estimate date to report date difference
    - metric_standardized: REVENUE, EPS_NORMALIZED, EBITDA, etc.
    - currency, scale: Currency and precision info
    - value_mean, value_median, value_high, value_low: Consensus values
    - num_analysts: Number of analysts contributing
    - std_dev: Standard deviation (analyst disagreement)
    - period_type: ANNUAL or QUARTERLY
    - is_final: TRUE if this was the last estimate before report

    Source: silver_capiq_estimates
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

    -- Additional context (Capital IQ specific)
    spglobal_company_id,
    period_end_date,
    report_date,
    estimate_end_date,
    is_current,
    estimate_consensus_id,

    -- Metadata
    ingested_at,
    updated_at

from {{ ref('silver_capiq_estimates') }}
