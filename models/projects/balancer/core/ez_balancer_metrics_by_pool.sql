{{
    config(
        materialized='table',
        snowflake_warehouse='BALANCER',
        database='BALANCER',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_pool'
    )
}}

with swap_metrics as (
    SELECT
        block_timestamp::date as date,
        pool_address,
        count(*) as number_of_swaps,
        count(distinct sender) as unique_traders,
        sum(trading_volume) as trading_volume,
        sum(fee_usd) as trading_fees,
        sum(treasury_cash_flow) as revenue,
        sum(service_cash_flow) as primary_supply_side_revenue,
        sum(service_cash_flow) as service_fee_allocation,
        sum(treasury_cash_flow) as treasury_fee_allocation,
        sum(vebal_cash_flow) as staking_fee_allocation
    FROM {{ ref('ez_balancer_dex_swaps') }}
    group by 1,2
)
, tvl as (
    SELECT
        date,
        pool_address,
        sum(amount_usd) as tvl_usd
    FROM {{ ref('fact_balancer_tvl_by_chain_and_token') }}
    group by 1,2
)
, date_pool_spine as (
    {{
        custom_date_spine(
            ctes_list=['swap_metrics', 'tvl'],
            column_name='pool_address'
        )
    }}
)

select
    date_pool_spine.date
    , date_pool_spine.pool_address

    -- Standardized Metrics
    -- Usage/Sector Metrics
    , coalesce(swap_metrics.unique_traders, 0) as spot_dau
    , coalesce(swap_metrics.unique_traders, 0) as dau
    , coalesce(swap_metrics.number_of_swaps, 0) as spot_txns
    , coalesce(swap_metrics.number_of_swaps, 0) as txns
    , coalesce(swap_metrics.trading_volume, 0) as spot_volume
    , coalesce(tvl.tvl_usd, 0) as spot_tvl
    , coalesce(tvl.tvl_usd, 0) as tvl



    -- Money Metrics
    , coalesce(swap_metrics.trading_fees, 0) as spot_fees
    , coalesce(swap_metrics.trading_fees, 0) as fees
    , coalesce(swap_metrics.service_fee_allocation, 0) as lp_fee_allocation
    , coalesce(swap_metrics.treasury_fee_allocation, 0) as treasury_fee_allocation
    , coalesce(swap_metrics.staking_fee_allocation, 0) as staking_fee_allocation

    -- Financial Statement Metrics
    , swap_metrics.revenue
    , swap_metrics.staking_fee_allocation as staking_revenue

from date_pool_spine
left join swap_metrics
    on date_pool_spine.date = swap_metrics.date
    and date_pool_spine.pool_address = swap_metrics.pool_address
left join tvl
    on date_pool_spine.date = tvl.date
    and date_pool_spine.pool_address = tvl.pool_address
where {{ filter_null_metrics(['swap_metrics', 'tvl']) }}