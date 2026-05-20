{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ai_agent_enabled", "production"]
    )
}}
-- Liquidation Revenue can not be calculated by token. This is becuase the revenue is based on
-- the difference between the collateral revieved and the debt repaid
with
    aave_key_lending_metrics as (
        select
            date
            , coalesce(cg.symbol, pt.symbol) as symbol
            , sum(borrows) as outstanding_supply_nominal
            , sum(borrows_usd) as outstanding_supply
            , sum(supply) as net_deposits_nominal
            , sum(supply_usd) as net_deposits
            -- Tokens with no deposits but active borrows (e.g. GHO, which is minted/borrowed
            -- as a CDP stablecoin, not supplied by depositors) would produce negative TVL.
            -- Floor these to 0 so they don't drag down the aggregate.
            , case
                when coalesce(sum(supply), 0) <= 0 and coalesce(sum(borrows), 0) > 0 then 0
                else coalesce(net_deposits_nominal, 0) - coalesce(outstanding_supply_nominal, 0)
            end as tvl_nominal
            , case
                when coalesce(sum(supply_usd), 0) <= 0 and coalesce(sum(borrows_usd), 0) > 0 then 0
                else coalesce(net_deposits, 0) - coalesce(outstanding_supply, 0)
            end as tvl
            , sum(deposit_revenue) as supply_side_deposit_revenue
            , sum(deposit_revenue_nominal) as supply_side_deposit_revenue_nominal
            , sum(interest_rate_fees) as interest_rate_fees
            , sum(interest_rate_fees_nominal) as interest_rate_fees_nominal
            , sum(reserve_factor_revenue) as reserve_factor_revenue
            , sum(reserve_factor_revenue_nominal) as reserve_factor_revenue_nominal
            , avg(liquidity_apy) as lend_apy
            , avg(variable_borrow_apy) as borrow_apy
        from {{ref("fact_aave_deposits_borrows_lender_revenue")}} as deposits_borrows_lender_revenue
        left join {{ ref("dim_coingecko_token_map") }} cg
            on lower(cg.contract_address) = lower(deposits_borrows_lender_revenue.token_address)
            and lower(cg.chain) = lower(deposits_borrows_lender_revenue.chain)
        left join {{ ref('dim_pendle_pt_metadata')}} pt
            on lower(pt.pt_address) = lower(deposits_borrows_lender_revenue.token_address)
            and lower(pt.chain) = lower(deposits_borrows_lender_revenue.chain)
        group by 1, 2
    )
    , aave_flashloan_fees as (
        select
            date
            , cg.symbol
            , sum(amount) as flashloan_fees
            , sum(amount_native) as flashloan_fees_native
        from {{ref("fact_aave_all_flashloan_fees")}} as flashloan_fees
        left join {{ ref("dim_coingecko_token_map") }} cg
            on lower(cg.contract_address) = lower(flashloan_fees.token_address)
            and lower(cg.chain) = lower(flashloan_fees.chain)
        group by 1, 2
    )
    , liquidation_data as (
        select
            date
            , cg.symbol
            , sum(liq.protocol_fee) as liquidation_fee
            , sum(liq.protocol_fee_native) as liquidation_fee_native
            , sum(liq.liquidation_bonus) as liquidation_bonus
            , sum(liq.liquidation_bonus_native) as liquidation_bonus_native
        from {{ref("fact_aave_liquidations")}} liq
        left join {{ ref("dim_coingecko_token_map") }} cg
            on lower(cg.contract_address) = lower(liq.debt_asset)
            and lower(cg.chain) = lower(liq.chain)
        group by 1, 2
    )
    , aave_ecosystem_incentives as (
        select
            date
            , cg.symbol
            , sum(amount) as ecosystem_incentives
            , sum(amount_native) as ecosystem_incentives_native
        from {{ref("fact_aave_ecosystem_incentives")}} as ecosystem_incentives
        left join {{ ref("dim_coingecko_token_map") }} cg
            on lower(cg.contract_address) = lower(ecosystem_incentives.token_address)
            and lower(cg.chain) = lower(ecosystem_incentives.chain)
        group by 1, 2
    )
    , aave_treasury AS (
        SELECT * FROM {{ref("fact_aave_aavura_treasury")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v2_collector")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_safety_module")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_ecosystem_reserve")}}
    )
    , treasury AS (
        SELECT
            date
            , cg.symbol
            , sum(amount_usd) as treasury
            , sum(amount_nominal) as treasury_native
            , sum(case when token_address = '0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9' then amount_usd
                end) as own_token_treasury
            , sum(case when token_address = '0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9' then amount_nominal
                end) as own_token_treasury_native
            , sum(case when token_address <> '0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9' then amount_usd
                end) as net_treasury
            , sum(case when token_address <> '0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9' then amount_nominal
                end) as net_treasury_native
        FROM aave_treasury
        left join {{ ref("dim_coingecko_token_map") }} cg
            on lower(cg.contract_address) = lower(aave_treasury.token_address)
            and lower(cg.chain) = lower(aave_treasury.chain)
        GROUP BY 1, 2
    )    , dao_trading_revenue as (
        select
            date
            , cg.symbol
            , sum(trading_fees_usd) as trading_fees
            , sum(trading_fees_nominal) as trading_fees_nominal
        from {{ ref("fact_aave_dao_balancer_trading_fees")}} t1
        left join {{ ref("dim_coingecko_token_map") }} cg
            on lower(cg.contract_address) = lower(t1.token_address)
            and lower(cg.chain) = lower(t1.chain)
        group by 1, 2
    )
    , safety_incentives as (
        select
            date
            , cg.symbol
            , sum(amount_usd) as safety_incentives
            , sum(amount_nominal) as safety_incentives_nominal
        from {{ ref("fact_aave_dao_safety_incentives")}} t1
        left join {{ ref("dim_coingecko_token_map") }} cg
            on lower(cg.contract_address) = lower(t1.token_address)
            and lower(cg.chain) = lower(t1.chain)
        group by 1, 2
    )
    , gho_treasury_revenue as (
        SELECT
            date
            , cg.symbol
            , sum(reserve_factor_revenue_nominal) AS gho_revenue_nominal
            , SUM(reserve_factor_revenue) AS gho_revenue
        FROM {{ ref("fact_aave_deposits_borrows_lender_revenue")}}  t1
        left join {{ ref("dim_coingecko_token_map") }} cg
            on lower(cg.contract_address) = lower(t1.token_address)
            and lower(cg.chain) = lower(t1.chain)
        WHERE token_address = lower('0x40D16FC0246aD3160Ccc09B8D0D3A2cD28aE6C2f')
        group by 1, 2
    )
    , aave_buybacks as (
        select
            date
            , 'AAVE' as symbol
            , sum(buybacks) as buybacks
            , sum(buybacks_native) as buybacks_native
        from {{ ref('fact_aave_buybacks') }}
        group by 1, 2
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'aave_key_lending_metrics',
                'aave_flashloan_fees',
                'liquidation_data',
                'aave_ecosystem_incentives',
                'treasury',
                'dao_trading_revenue',
                'safety_incentives',
                'gho_treasury_revenue',
                'aave_buybacks'
            ],
            column_name='symbol'
        ) }}
    )
select
    date_spine.date
    , upper(coalesce(date_spine.symbol, 'Other')) as token -- some tokens don't have a symbol in coingecko

    -- Standardized metrics
    , coalesce(interest_rate_fees_nominal, 0) as interest_rate_fees_native
    , coalesce(interest_rate_fees, 0) as interest_rate_fees
    , coalesce(flashloan_fees_native, 0) as flashloan_fees_native
    , flashloan_fees
    , gho_revenue_nominal as gho_fees_native
    , gho_revenue as gho_fees
    , liquidation_data.liquidation_fee as liquidation_fees
    , liquidation_data.liquidation_fee_native as liquidation_fees_native
    , liquidation_data.liquidation_bonus as lending_liquidation_bonus -- seen as a fee paid by the user being liquidated
    , liquidation_data.liquidation_bonus_native as lending_liquidation_bonus_native

    -- Fees (note GHO fees are already included within the interest rate fees)
    , coalesce(interest_rate_fees, 0) + coalesce(flashloan_fees, 0) + coalesce(liquidation_data.liquidation_bonus, 0) as fees
    , coalesce(interest_rate_fees_nominal, 0) + coalesce(flashloan_fees_native, 0) + coalesce(liquidation_data.liquidation_bonus_native, 0) as fees_native

    -- Fee allocations
    , supply_side_deposit_revenue + flashloan_fees as service_fee_allocation
    , supply_side_deposit_revenue_nominal + flashloan_fees_native as service_fee_allocation_native
    , liquidation_data.liquidation_bonus as liquidator_fee_allocation
    , liquidation_data.liquidation_bonus_native as liquidator_fee_allocation_native
    , reserve_factor_revenue as reserve_factor_treasury_fee_allocation
    , reserve_factor_revenue_nominal as reserve_factor_treasury_fee_allocation_native
    , trading_fees as dao_treasury_fee_allocation
    , trading_fees_nominal as dao_treasury_fee_allocation_native
    , gho_revenue as gho_treasury_fee_allocation
    , gho_revenue_nominal as gho_treasury_fee_allocation_native
    , coalesce(reserve_factor_revenue, 0) + coalesce(trading_fees, 0) + coalesce(liquidation_data.liquidation_fee, 0) as treasury_fee_allocation
    , coalesce(reserve_factor_revenue_nominal, 0) + coalesce(trading_fees_nominal, 0) + coalesce(liquidation_data.liquidation_fee_native, 0) as treasury_fee_allocation_native

    -- Revenue (note GHO revenue is already included in the reserve factor revenue)
    , coalesce(reserve_factor_revenue, 0) + coalesce(trading_fees, 0) + coalesce(liquidation_data.liquidation_fee, 0) as revenue
    , coalesce(reserve_factor_revenue_nominal, 0) + coalesce(trading_fees_nominal, 0) + coalesce(liquidation_data.liquidation_fee_native, 0) as revenue_native
    , coalesce(ecosystem_incentives_native, 0) + coalesce(safety_incentives_nominal, 0) as token_incentives_native
    , coalesce(ecosystem_incentives, 0) + coalesce(safety_incentives, 0) as token_incentives

    -- Earnings
    , coalesce(revenue_native, 0) - coalesce(token_incentives_native, 0) as earnings_native
    , coalesce(revenue, 0) - coalesce(token_incentives, 0) as earnings

    -- Buybacks (protocol-level, only for AAVE token)
    , aave_buybacks.buybacks_native
    , aave_buybacks.buybacks

    -- Lending
    , outstanding_supply as lending_loans
    , outstanding_supply_nominal as lending_loans_native
    , net_deposits as lending_deposits
    , net_deposits_nominal as lending_deposits_native
    , coalesce(net_deposits, 0) - coalesce(outstanding_supply, 0) as lending_borrowing_capacity
    , coalesce(net_deposits_nominal, 0) - coalesce(outstanding_supply_nominal, 0) as lending_borrowing_capacity_native
    , tvl
    , tvl_nominal as tvl_native

    -- Treasury
    , treasury as treasury
    , treasury_native as treasury_native
    , own_token_treasury as own_token_treasury
    , own_token_treasury_native as own_token_treasury_native
    , net_treasury as net_treasury
    , net_treasury_native as net_treasury_native

    -- APY
    , lend_apy
    , borrow_apy
from date_spine
left join aave_key_lending_metrics
    on date_spine.date = aave_key_lending_metrics.date
    and date_spine.symbol = aave_key_lending_metrics.symbol
left join aave_flashloan_fees
    on date_spine.date = aave_flashloan_fees.date
    and date_spine.symbol = aave_flashloan_fees.symbol
left join liquidation_data
    on date_spine.date = liquidation_data.date
    and date_spine.symbol = liquidation_data.symbol
left join aave_ecosystem_incentives
    on date_spine.date = aave_ecosystem_incentives.date
    and date_spine.symbol = aave_ecosystem_incentives.symbol
left join dao_trading_revenue
    on date_spine.date = dao_trading_revenue.date
    and date_spine.symbol = dao_trading_revenue.symbol
left join safety_incentives
    on date_spine.date = safety_incentives.date
    and date_spine.symbol = safety_incentives.symbol
left join gho_treasury_revenue
    on date_spine.date = gho_treasury_revenue.date
    and date_spine.symbol = gho_treasury_revenue.symbol
left join treasury
    on date_spine.date = treasury.date
    and date_spine.symbol = treasury.symbol
left join aave_buybacks
    on date_spine.date = aave_buybacks.date
    and date_spine.symbol = aave_buybacks.symbol
where {{ filter_null_metrics(['aave_key_lending_metrics', 'aave_flashloan_fees', 'liquidation_data', 'aave_ecosystem_incentives', 'dao_trading_revenue', 'safety_incentives', 'gho_treasury_revenue', 'treasury', 'aave_buybacks']) }}
