{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'MAPLE',
        database = 'MAPLE',
        schema = 'core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias = 'ez_metrics_by_chain'
    )
}}

WITH maple_metrics AS (
    SELECT
        date
        , 'ethereum' as chain

        -- Usage Data
        , token_holder_count
        , lending_tvl
        , tvl
        , lending_deposits
        , lending_loans
        , lending_loan_capacity
        , lending_borrowing_capacity

        -- Fee Data
        , interest_fees
        , platform_service_fees
        , delegate_service_fees
        , fees
        , lp_fee_allocation
        , treasury_fee_allocation
        , other_fee_allocation
        , buybacks_native
        , buybacks

        -- Fees
        , revenue
        , token_incentives
        , total_expenses
        , earnings

        -- Treasury Data
        , treasury
        , net_treasury
        , own_token_treasury

        --Supply Data
        , gross_emissions_native
        , gross_emissions
        , total_supply_native
        , circulating_supply_native
        , outstanding_supply_native

        -- Usage Data
        , utilization_ratio
        , capital_efficiency
        , apy_30day
        , apy_7day
        , mean_deposit
        , mean_withdrawal
        , median_deposit
        , median_withdrawal

        , total_staked_native
    FROM {{ ref('ez_maple_metrics') }}
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['maple_metrics'], column_name='chain') }}
)

SELECT
    date_spine.date
    , date_spine.chain

    -- Usage Data
    , maple_metrics.token_holder_count
    , maple_metrics.lending_tvl
    , maple_metrics.tvl
    , maple_metrics.lending_deposits
    , maple_metrics.lending_loans
    , maple_metrics.lending_loan_capacity
    , maple_metrics.lending_borrowing_capacity

    -- Fee Data
    , maple_metrics.interest_fees
    , maple_metrics.platform_service_fees
    , maple_metrics.delegate_service_fees
    , maple_metrics.fees
    , maple_metrics.lp_fee_allocation
    , maple_metrics.treasury_fee_allocation
    , maple_metrics.other_fee_allocation
    , maple_metrics.buybacks_native
    , maple_metrics.buybacks

    -- Fees
    , maple_metrics.revenue
    , maple_metrics.token_incentives
    , maple_metrics.total_expenses
    , maple_metrics.earnings

    -- Treasury Data
    , maple_metrics.treasury
    , maple_metrics.net_treasury
    , maple_metrics.own_token_treasury

    --Supply Data
    , maple_metrics.gross_emissions_native
    , maple_metrics.gross_emissions
    , maple_metrics.total_supply_native
    , maple_metrics.circulating_supply_native
    , maple_metrics.outstanding_supply_native

    -- Usage Data
    , maple_metrics.utilization_ratio
    , maple_metrics.capital_efficiency
    , maple_metrics.apy_30day
    , maple_metrics.apy_7day
    , maple_metrics.mean_deposit
    , maple_metrics.mean_withdrawal
    , maple_metrics.median_deposit
    , maple_metrics.median_withdrawal

    , maple_metrics.total_staked_native
FROM date_spine
LEFT JOIN maple_metrics USING (date, chain)
