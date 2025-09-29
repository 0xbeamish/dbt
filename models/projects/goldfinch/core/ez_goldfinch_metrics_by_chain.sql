{{
    config(
        materialized="view"
        , snowflake_warehouse="GOLDFINCH"
        , database="goldfinch"
        , schema="core"
        , alias="ez_metrics_by_chain"
        , tags=["ez_metrics"]
    )
}}

select
    date
    , 'ethereum' as chain

   -- Usage Data
    , lending_deposits
    , lending_loans
    , lending_loan_capacity
    , lending_tvl -- TODO: This is not the same as the TVL in the market data
    , tvl
    , token_holder_count

    -- Fee Data
    , interest_fees
    , withdrawal_fees
    , fees
    , lp_fee_allocation
    , treasury_fee_allocation 
        -- This is cashflow to the DAO-controlled treasury
    
    -- Financial Statements
    , revenue as passive_revenue
    , revenue
    , token_incentives
    , earnings

    -- Treasury Data
    , treasury
    , net_treasury
    , own_token_treasury
from {{ ref('ez_goldfinch_metrics') }}
