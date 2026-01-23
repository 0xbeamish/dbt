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
        , cg.symbol AS symbol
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

, date_spine as (
    SELECT date_spine.date, dimensions.token
    FROM {{ ref('dim_date_spine') }} date_spine
    CROSS JOIN (SELECT DISTINCT UPPER(COALESCE(symbol, 'Other')) as token FROM tydro_key_lending_metrics) dimensions
    WHERE date_spine.date >= (SELECT MIN(date) FROM tydro_key_lending_metrics)
)

SELECT
    date_spine.date
    , date_spine.token -- some tokens don't have a symbol in coingecko

    -- Standardized metrics
    , COALESCE(tydro_key_lending_metrics.interest_rate_fees, 0) AS interest_rate_fees
    , COALESCE(tydro_key_lending_metrics.interest_rate_fees, 0) AS fees

    -- Fee allocations
    , tydro_key_lending_metrics.supply_side_deposit_revenue AS service_fee_allocation
    , tydro_key_lending_metrics.reserve_factor_revenue AS reserve_factor_treasury_fee_allocation
    , COALESCE(tydro_key_lending_metrics.reserve_factor_revenue, 0) AS revenue

    -- Lending
    , tydro_key_lending_metrics.outstanding_supply AS lending_loans
    , tydro_key_lending_metrics.outstanding_supply_nominal AS lending_loans_native
    , tydro_key_lending_metrics.net_deposits AS lending_deposits
    , tydro_key_lending_metrics.net_deposits_nominal AS lending_deposits_native
    , tydro_key_lending_metrics.tvl
    , tydro_key_lending_metrics.tvl_nominal AS tvl_native

FROM date_spine
LEFT JOIN tydro_key_lending_metrics
    ON date_spine.date = tydro_key_lending_metrics.date
    AND date_spine.token = UPPER(COALESCE(tydro_key_lending_metrics.symbol, 'Other'))
