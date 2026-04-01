{{
    config(
        materialized="table",
        snowflake_warehouse="STAKEWISE",
        database="stakewise",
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
        from {{ ref('fact_stakewise_staked_eth_count_with_USD_and_change') }}
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
            'staked_eth_metrics'
        ], column_name='chain') }}
    )
select
     date_spine.date
    , 'stakewise' as artemis_id
    , date_spine.chain

    --Usage Data
    , staked_eth_metrics.num_staked_eth as lst_tvl_native
    , staked_eth_metrics.amount_staked_usd as lst_tvl
    , staked_eth_metrics.num_staked_eth as tvl_native
    , staked_eth_metrics.amount_staked_usd as tvl
from date_spine
left join staked_eth_metrics using (date, chain)
