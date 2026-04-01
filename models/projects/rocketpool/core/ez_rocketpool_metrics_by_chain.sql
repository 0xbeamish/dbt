{{
    config(
        materialized="view",
        snowflake_warehouse="ROCKETPOOL",
        database="rocketpool",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    staked_eth_metrics as (
        select
            date,
            'ethereum' as chain,
            num_staked_eth,
            amount_staked_usd,
            num_staked_eth_net_change,
            amount_staked_usd_net_change
        from {{ ref('fact_rocketpool_staked_eth_count_with_USD_and_change') }}
    )
    , rocketpool_metrics as (
        select
            date,
            'ethereum' as chain,
            lst_tvl_native,
            lst_tvl,
            tvl_native,
            tvl,
            block_rewards,
            mev_priority_fees,
            lst_deposit_fees,
            yield_generated,
            fees,
            validator_fee_allocation,
            service_fee_allocation,
            revenue,
            token_incentives,
            operating_expenses,
            total_expenses,
            earnings
        from {{ ref('ez_rocketpool_metrics') }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'staked_eth_metrics',
                'rocketpool_metrics'
            ],
            column_name='chain'
        ) }}
    )
select 
    date_spine.date
    , 'rocketpool' as artemis_id
    , date_spine.chain

    --Standardized Metrics
    --Usage Metrics
    , rocketpool_metrics.lst_tvl_native
    , rocketpool_metrics.lst_tvl
    , rocketpool_metrics.tvl_native
    , rocketpool_metrics.tvl

    --Fee Metrics
    , rocketpool_metrics.block_rewards
    , rocketpool_metrics.mev_priority_fees
    , rocketpool_metrics.lst_deposit_fees
    , rocketpool_metrics.yield_generated
    , rocketpool_metrics.fees
    , rocketpool_metrics.validator_fee_allocation
    , rocketpool_metrics.service_fee_allocation
    
    --Financial Statement Metrics
    , rocketpool_metrics.revenue
    , rocketpool_metrics.token_incentives
    , rocketpool_metrics.operating_expenses
    , rocketpool_metrics.total_expenses
    , rocketpool_metrics.earnings
    
from date_spine
left join staked_eth_metrics using(date, chain)
left join rocketpool_metrics using(date, chain)