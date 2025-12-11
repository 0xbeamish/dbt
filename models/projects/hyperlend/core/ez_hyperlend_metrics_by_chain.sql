{{
    config(
        snowflake_warehouse="HYPERLEND",
        database="hyperlend",
        schema="core",
        alias="ez_metrics_by_chain",
    )
}}

{% set backfill_date = var("backfill_date", None) %}

SELECT
    date
    , artemis_id
    , 'hyperevm' AS chain
    , lending_loans
    , lending_deposits
    , lending_loan_capacity
    , lending_tvl
    , tvl
    , lending_liquidations
    , lending_liquidation_bonus
    , interest_rate_fees
    , deposit_fees
    , liquidation_fees
    , reserve_factor_fees
    , fees
    , revenue
FROM {{ ref("ez_hyperlend_metrics") }}