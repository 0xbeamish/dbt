{{
    config(
        materialized="table",
        snowflake_warehouse="STADER",
        database="stader",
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
            chain,
            num_staked_eth,
            amount_staked_usd,
            num_staked_eth_net_change,
            amount_staked_usd_net_change
        from {{ ref('fact_ethx_staked_eth_count_with_usd_and_change') }}
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
            'staked_eth_metrics'
        ], column_name='chain') }}
    )
    
select
    date_spine.date,
    'stader' as app,
    'DeFi' as category,
    date_spine.chain,

    --Standardized Metrics
    staked_eth_metrics.num_staked_eth as tvl_native
    , staked_eth_metrics.amount_staked_usd as tvl

from date_spine
left join staked_eth_metrics using (date, chain)
