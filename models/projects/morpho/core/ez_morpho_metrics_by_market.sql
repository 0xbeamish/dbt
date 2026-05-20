{{
    config(
        materialized="table",
        snowflake_warehouse="MORPHO",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with morpho_data as (
    SELECT
        date,
        chain,
        id as market,
        loan_token as loan_token_address,
        loan_symbol,
        collateral_token as collateral_token_address,
        collat_symbol as collateral_symbol,
        collat_native as collateral_native,
        collateral,
        supply_native as lending_loan_capacity_native,
        supply as lending_loan_capacity,
        coalesce(supply_native, 0) - coalesce(borrow_native, 0) as lending_borrowing_capacity_native,
        coalesce(supply, 0) - coalesce(borrow, 0) as lending_borrowing_capacity,
        borrow_native as lending_loans_native,
        borrow as lending_loans,
        tvl,
        interest_fees_native as lending_interest_fees_native,
        interest_fees as lending_interest_fees
    FROM {{ ref('fact_morpho_daily_metrics_by_market') }}
)
, date_spine as (
    SELECT date_spine.date, dimensions.chain, dimensions.market
    FROM {{ ref('dim_date_spine') }} date_spine
    CROSS JOIN (SELECT DISTINCT chain, market FROM morpho_data) dimensions
    WHERE date_spine.date >= (SELECT MIN(date) FROM morpho_data)
        and date_spine.date < to_date(sysdate())
)

SELECT
    date_spine.date,
    date_spine.chain,
    date_spine.market,
    morpho_data.loan_token_address,
    morpho_data.loan_symbol,
    morpho_data.collateral_token_address,
    morpho_data.collateral_symbol,
    morpho_data.collateral_native,
    morpho_data.collateral,
    morpho_data.lending_loan_capacity_native,
    morpho_data.lending_loan_capacity,
    morpho_data.lending_borrowing_capacity_native,
    morpho_data.lending_borrowing_capacity,
    morpho_data.lending_loans_native,
    morpho_data.lending_loans,
    morpho_data.tvl,
    morpho_data.lending_interest_fees_native,
    morpho_data.lending_interest_fees
FROM date_spine
LEFT JOIN morpho_data using (date, chain, market)