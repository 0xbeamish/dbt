{{
    config(
        materialized="table",
        snowflake_warehouse="TYDRO",
        database="tydro",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics"],
    )
}}

WITH tydro_key_lending_metrics AS (
    SELECT
        date
        , COALESCE(cg.symbol, lending_daily.token_address) AS symbol
        , SUM(borrows) AS outstanding_supply_nominal
        , SUM(borrows_usd) AS outstanding_supply
        , SUM(supply) AS net_deposits_nominal
        , SUM(supply_usd) AS net_deposits
        , COALESCE(net_deposits_nominal, 0) - COALESCE(outstanding_supply_nominal, 0) AS tvl_nominal
        , COALESCE(net_deposits, 0) - COALESCE(outstanding_supply, 0) AS tvl
        , SUM(deposit_revenue) AS supply_side_deposit_revenue
        , SUM(interest_rate_fees) AS interest_rate_fees
        , SUM(reserve_factor_revenue) AS reserve_factor_revenue
    FROM {{ ref("fact_tydro_ink_deposits_borrows_lender_revenue") }} AS lending_daily
    LEFT JOIN {{ ref("dim_coingecko_token_map") }} cg
        ON LOWER(cg.contract_address) = LOWER(lending_daily.token_address)
        AND LOWER(cg.chain) = LOWER(lending_daily.chain)
    GROUP BY 1, 2
)

SELECT
    date
    , UPPER(COALESCE(symbol, 'Other')) AS token -- some tokens don't have a symbol in coingecko

    -- Standardized metrics
    , COALESCE(interest_rate_fees, 0) AS interest_rate_fees
    , COALESCE(interest_rate_fees, 0) AS fees

    -- Fee allocations
    , supply_side_deposit_revenue AS service_fee_allocation
    , reserve_factor_revenue AS reserve_factor_treasury_fee_allocation
    , COALESCE(reserve_factor_revenue, 0) AS revenue

    -- Lending
    , outstanding_supply AS lending_loans
    , outstanding_supply_nominal AS lending_loans_native
    , net_deposits AS lending_deposits
    , net_deposits_nominal AS lending_deposits_native
    , tvl
    , tvl_nominal AS tvl_native

FROM tydro_key_lending_metrics
WHERE date < TO_DATE(SYSDATE())
