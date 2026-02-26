{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"]
    )
}}

/*
    Unified Estimates Model

    This model provides a standardized interface for consensus estimates
    across all data sources, filtered to only include active companies
    from our curated equity_companies dimension.

    Currently supports:
    - Capital IQ (S&P Global)

    Future sources can be added via UNION ALL with appropriate field mapping.

    Schema Contract:
    - unique_id: Unique identifier for this estimate observation
    - cik: SEC CIK identifier (foreign key to company dimension)
    - ticker: Stock ticker symbol
    - fiscal_year: Fiscal year being estimated
    - fiscal_period: FY (annual), Q1-Q4 (quarterly)
    - estimate_date: When this consensus existed (snapshot date)
    - days_to_report: Days from estimate to actual report date
    - metric_standardized: REVENUE, EPS_NORMALIZED, EBITDA, etc.
    - currency: ISO currency code
    - value_mean, value_median, value_high, value_low: Consensus values
    - num_analysts: Number of analysts contributing
    - std_dev: Standard deviation (analyst disagreement)
    - period_type: ANNUAL or QUARTERLY
    - is_final: TRUE if this was the last estimate before report
    - data_source: Source of the data (capiq, etc.)
*/

with active_companies as (
    select
        cik,
        ticker
    from {{ ref('dim_equity_companies') }}
    where is_active = true
),

capiq as (
    select
        e.unique_id,
        e.cik,
        ac.ticker,
        e.fiscal_year,
        e.fiscal_period,
        e.estimate_date,
        e.days_to_report,
        e.metric_standardized,
        e.currency,
        e.value_mean,
        e.value_median,
        e.value_high,
        e.value_low,
        e.num_analysts,
        e.std_dev,
        e.period_type,
        e.is_final,
        e.period_end_date,
        e.report_date,
        e.is_current,
        e.data_source
    from {{ ref('gold_capiq_estimates') }} e
    inner join active_companies ac
        on e.cik = ac.cik
)

select * from capiq

-- Future: UNION ALL other sources
