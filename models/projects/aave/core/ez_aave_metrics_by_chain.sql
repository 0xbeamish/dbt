{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    aave_key_lending_metrics as (
        select
            date
            , chain
            , sum(borrows_usd) as outstanding_supply
            , sum(supply_usd) as net_deposits
            -- Tokens with no deposits but active borrows (e.g. GHO, which is minted/borrowed
            -- as a CDP stablecoin, not supplied by depositors) would produce negative TVL.
            -- Floor these to 0 so they don't drag down the aggregate.
            , sum(
                case
                    when coalesce(supply_usd, 0) <= 0 and coalesce(borrows_usd, 0) > 0 then 0
                    else coalesce(supply_usd, 0) - coalesce(borrows_usd, 0)
                end
            ) as tvl
            , sum(deposit_revenue) as supply_side_deposit_revenue
            , sum(interest_rate_fees) as interest_rate_fees
            , sum(reserve_factor_revenue) as reserve_factor_revenue
        from {{ref("fact_aave_deposits_borrows_lender_revenue")}}
        group by 1, 2
    )
    , aave_flashloan_fees as (
        select
            date
            , chain
            , sum(amount) as flashloan_fees
        from {{ref("fact_aave_all_flashloan_fees")}}
        group by 1, 2
    )
    , liquidation_data as (
        select
            date
            , chain
            , sum(protocol_fee) as liquidation_fee
            , sum(liquidation_bonus) as liquidation_bonus
            , sum(liquidated_collateral_amount) as collateral_liquidated
        from {{ref("fact_aave_liquidations")}}
        group by 1, 2
    )
    , aave_treasury as (
        select * from {{ref("fact_aave_aavura_treasury")}}
        union all
        select * from {{ref("fact_aave_v2_collector")}}
        union all
        select * from {{ref("fact_aave_safety_module")}}
        union all
        select * from {{ref("fact_aave_ecosystem_reserve")}}
    )
    , treasury AS (
        SELECT
            date
            , chain
            , sum(amount_usd) as treasury
            , sum(case when token_address = '0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9' then amount_usd
                end) as own_token_treasury
            , sum(case when token_address = '0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9' then amount_nominal
                end) as own_token_treasury_native
            , sum(case when token_address <> '0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9' then amount_usd
                end) as net_treasury
        FROM aave_treasury
        GROUP BY 1, 2
    )
    , aave_ecosystem_incentives as (
        select
            date
            , chain
            , sum(amount) as ecosystem_incentives
        from {{ref("fact_aave_ecosystem_incentives")}}
        group by 1, 2
    )
    , dao_trading_revenue as (
        select
            date
            , chain
            , sum(trading_fees_usd) as trading_fees
        from {{ ref("fact_aave_dao_balancer_trading_fees")}}
        group by 1, 2
    )
    , safety_incentives as (
        select
            date
            , chain
            , sum(amount_usd) as safety_incentives
        from {{ ref("fact_aave_dao_safety_incentives")}}
        group by 1, 2
    )
    , gho_treasury_revenue as (
        SELECT
            date
            , chain
            , SUM(reserve_factor_revenue) AS gho_revenue
        FROM {{ ref("fact_aave_deposits_borrows_lender_revenue")}}
        WHERE token_address = lower('0x40D16FC0246aD3160Ccc09B8D0D3A2cD28aE6C2f')
        GROUP BY 1, 2
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'aave_key_lending_metrics',
                'aave_flashloan_fees',
                'liquidation_data',
                'treasury',
                'aave_ecosystem_incentives',
                'dao_trading_revenue',
                'safety_incentives',
                'gho_treasury_revenue'
            ],
            column_name='chain'
        ) }}
    )

select
    date_spine.date
    , date_spine.chain

    -- Standardized metrics

    -- Usage metrics
    , outstanding_supply as lending_loans
    , net_deposits as lending_deposits
    , tvl
    , liquidation_data.collateral_liquidated as lending_liquidations
    , liquidation_data.liquidation_bonus as lending_liquidation_bonus

    -- Fee Metrics
    , interest_rate_fees as interest_rate_fees
    , flashloan_fees
    , gho_revenue as gho_fees
    , liquidation_fee as liquidation_fees
    , coalesce(interest_rate_fees, 0) + coalesce(flashloan_fees, 0) + coalesce(liquidation_bonus, 0) as fees

    -- Allocation metrics
    , supply_side_deposit_revenue + flashloan_fees as service_fee_allocation
    , liquidation_bonus as liquidator_fee_allocation
    , reserve_factor_revenue as reserve_factor_treasury_fee_allocation
    , trading_fees as dao_treasury_fee_allocation
    , gho_revenue as gho_treasury_fee_allocation
    , coalesce(reserve_factor_revenue, 0) + coalesce(trading_fees, 0) + coalesce(liquidation_fee, 0) as treasury_fee_allocation

    -- Financial Statements
    , coalesce(reserve_factor_revenue, 0) + coalesce(trading_fees, 0) + coalesce(liquidation_fee, 0) as revenue
    , ecosystem_incentives
    , safety_incentives
    , coalesce(ecosystem_incentives, 0) + coalesce(safety_incentives, 0) as token_incentives
    , coalesce(revenue, 0) - coalesce(token_incentives, 0) as earnings

    -- Treasury Metrics
    , treasury.treasury as treasury
    , treasury.own_token_treasury as own_token_treasury
    , treasury.net_treasury as net_treasury

from date_spine
left join aave_key_lending_metrics using (date, chain)
left join aave_flashloan_fees using (date, chain)
left join liquidation_data using (date, chain)
left join aave_ecosystem_incentives using (date, chain)
left join dao_trading_revenue using (date, chain)
left join safety_incentives using (date, chain)
left join gho_treasury_revenue using (date, chain)
left join treasury using (date, chain)
