{{
    config(
        materialized="table",
        snowflake_warehouse="BSC_SM",
        database="bsc",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ai_agent_enabled", "production"]
    )
}}

with
    staked_eth_metrics as (
        select
            date,
            chain,
            num_staked_eth,
            amount_staked_usd,
            num_staked_eth_net_change,
            amount_staked_usd_net_change
        from {{ ref('fact_binance_staked_eth_count_with_usd_and_change') }}
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
            'staked_eth_metrics'
        ], column_name='chain') }}
    )
select
    date_spine.date,
    'binance' as app,
    'DeFi' as category,
    date_spine.chain,
    staked_eth_metrics.num_staked_eth,
    staked_eth_metrics.amount_staked_usd,
    staked_eth_metrics.num_staked_eth_net_change,
    staked_eth_metrics.amount_staked_usd_net_change

    -- Standardized Metrics
    -- Usage Metrics
    , COALESCE(staked_eth_metrics.num_staked_eth, 0) as lst_tvl_native
    , COALESCE(staked_eth_metrics.num_staked_eth, 0) as tvl_native
    , COALESCE(staked_eth_metrics.amount_staked_usd, 0) as lst_tvl
    , COALESCE(staked_eth_metrics.num_staked_eth_net_change, 0) as lst_tvl_native_net_change
    , COALESCE(staked_eth_metrics.num_staked_eth_net_change, 0) as tvl_native_net_change
from date_spine
left join staked_eth_metrics using (date, chain)
