{{
    config(
        snowflake_warehouse="TYDRO",
        database="tydro",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

SELECT
    date
    , artemis_id
    , 'ink' AS chain
    , lending_loans
    , lending_deposits
    , lending_loan_capacity
    , lending_tvl
    , tvl
    , lending_liquidations
    , lending_liquidation_bonus
    , lending_interest_fees
    , liquidation_fees
    , reserve_factor_fees
    , fees
    , revenue
FROM {{ ref("ez_tydro_metrics") }}
