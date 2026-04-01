{{
    config(
        materialized="table",
        snowflake_warehouse="ETHERFI",
        database="etherfi",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    restaked_eth_metrics as (
        select
            date,
            chain,
            num_restaked_eth,
            amount_restaked_usd,
            num_restaked_eth_net_change,
            amount_restaked_usd_net_change
        from {{ ref('fact_etherfi_restaked_eth_count_with_usd_and_change') }}
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=['restaked_eth_metrics'], column_name='chain') }}
    )
select
    date_spine.date
    , 'etherfi' as artemis_id
    , date_spine.chain

    --Standardized Metrics
    , restaked_eth_metrics.num_restaked_eth as lrt_tvl_native
    , restaked_eth_metrics.amount_restaked_usd as lrt_tvl
    , restaked_eth_metrics.num_restaked_eth as tvl_native
    , restaked_eth_metrics.amount_restaked_usd as tvl
from date_spine
left join restaked_eth_metrics using (date, chain)
