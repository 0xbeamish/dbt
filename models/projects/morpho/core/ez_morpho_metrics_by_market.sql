{{
    config(
        materialized="table",
        snowflake_warehouse="MORPHO",
        database="morpho",
        schema="core",
        tags=["ez_metrics"],
        alias="ez_metrics_by_market"
    )
}}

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
    borrow_native as lending_loans_native,
    borrow as lending_loans,
    tvl,
    interest_fees_native as lending_interest_fees_native,
    interest_fees as lending_interest_fees,
FROM {{ ref('fact_morpho_daily_metrics_by_market') }}