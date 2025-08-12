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
    , lending_tvl
    , tvl 
    , lending_deposits
    , lending_loans
    , lending_loan_capacity

    -- Fee Data
    , interest_fees
    , platform_fees
    , delegate_fees
    , fees
    , staking_fee_allocation
    , treasury_fee_allocation
    , other_fee_allocation
    , dao_fee_allocation
    , buybacks
    , buybacks_native
    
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
    , premine_unlocks_native
    , gross_emissions_native
    , gross_emissions
    , circulating_supply_native
    
    -- Other Metrics
    , token_holder_count
FROM {{ ref('ez_maple_metrics') }}