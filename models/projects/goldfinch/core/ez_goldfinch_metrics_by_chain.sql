{{
    config(
        materialized="view"
        , snowflake_warehouse="GOLDFINCH"
        , database="goldfinch"
        , schema="core"
        , alias="ez_metrics_by_chain"
        , group="ez_metrics",
 tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with
    goldfinch_data as (
        select
            date,
            'ethereum' as chain,
            lending_deposits,
            lending_loans,
            lending_loan_capacity,
            lending_tvl,
            tvl,
            token_holder_count,
            interest_fees,
            withdrawal_fees,
            fees,
            lp_fee_allocation,
            treasury_fee_allocation,
            revenue,
            token_incentives,
            earnings,
            treasury,
            net_treasury,
            own_token_treasury
        from {{ ref('ez_goldfinch_metrics') }}
    ),
    date_spine as (
        {{ custom_date_spine(ctes_list=['goldfinch_data'], column_name='chain') }}
    )

select
    date_spine.date
    , date_spine.chain

   -- Usage Data
    , goldfinch_data.lending_deposits
    , goldfinch_data.lending_loans
    , goldfinch_data.lending_loan_capacity
    , goldfinch_data.lending_tvl -- TODO: This is not the same as the TVL in the market data
    , goldfinch_data.tvl
    , goldfinch_data.token_holder_count

    -- Fee Data
    , goldfinch_data.interest_fees
    , goldfinch_data.withdrawal_fees
    , goldfinch_data.fees
    , goldfinch_data.lp_fee_allocation
    , goldfinch_data.treasury_fee_allocation
        -- This is cashflow to the DAO-controlled treasury

    -- Financial Statements
    , goldfinch_data.revenue as passive_revenue
    , goldfinch_data.revenue
    , goldfinch_data.token_incentives
    , goldfinch_data.earnings

    -- Treasury Data
    , goldfinch_data.treasury
    , goldfinch_data.net_treasury
    , goldfinch_data.own_token_treasury
from date_spine
left join goldfinch_data using (date, chain)
