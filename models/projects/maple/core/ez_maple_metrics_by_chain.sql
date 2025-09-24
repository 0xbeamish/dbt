{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'MAPLE',
        database = 'MAPLE',
        schema = 'core',
        tags=["ez_metrics"],
        alias = 'ez_metrics_by_chain'
    )
}}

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
