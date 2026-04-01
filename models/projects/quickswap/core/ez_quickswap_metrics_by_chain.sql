{{
    config(
        materialized="table",
        snowflake_warehouse="QUICKSWAP",
        database="quickswap",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    trading_volume_by_chain as (
        select
            date,
            chain,
            sum(trading_volume) as trading_volume,
            sum(trading_fees) as trading_fees,
            sum(unique_traders) as unique_traders,
            sum(gas_cost_native) as gas_cost_native,
            sum(gas_cost_usd) as gas_cost_usd
        from {{ ref("fact_quickswap_polygon_trading_vol_fees_traders_by_pool") }}
        group by date, chain
    ),
    tvl_v2_by_chain as (
        select
            date,
            chain,
            sum(tvl) as tvl
        from {{ ref("fact_quickswap_polygon_tvl_by_pool") }}
        group by date, chain
    ),
    tvl_v3_by_chain as (
        select
            date,
            chain,
            sum(tvl) as tvl
        from {{ ref("fact_quickswap_v3_polygon_tvl_by_pool") }}
        group by date, chain
    ),
    tvl_by_chain as (
        select
            coalesce(v2.date, v3.date) as date,
            coalesce(v2.chain, v3.chain) as chain,
            coalesce(v2.tvl, 0) + coalesce(v3.tvl, 0) as tvl
        from tvl_v2_by_chain v2
        full outer join tvl_v3_by_chain v3 using (date, chain)
    )
     , token_incentives as (
        select
            day as date,
            'polygon' as chain,
            sum(TOTAL_DAILY_TOKEN_INCENTIVE) as token_incentives
        from {{ ref("fact_quickswap_polygon_token_incentives") }}
        group by date, chain
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'tvl_by_chain',
                'trading_volume_by_chain',
                'token_incentives'
            ],
            column_name='chain'
        ) }}
    )
select
    date_spine.date
    , 'quickswap' as artemis_id
    , date_spine.chain

    -- Usage Metrics

    -- Standardized Metrics
    -- Usage/Sector Metrics
    , trading_volume_by_chain.unique_traders as spot_dau
    , trading_volume_by_chain.unique_traders as dau
    , trading_volume_by_chain.trading_volume as spot_volume
    , tvl_by_chain.tvl
    , trading_volume_by_chain.gas_cost_native
    , trading_volume_by_chain.gas_cost_usd as gas_cost
    
    -- Fee Metrics
    , trading_volume_by_chain.trading_fees as spot_fees
    , trading_volume_by_chain.trading_fees as fees
    -- Fee allocation (V2: all to LPs, V3: 85% to LPs, 15% protocol)
    , trading_volume_by_chain.trading_fees as lp_fee_allocation

    -- Token Incentives
    , coalesce(token_incentives.token_incentives, 0) as token_incentives

from date_spine
left join tvl_by_chain using(date, chain)
left join trading_volume_by_chain using(date, chain)
left join token_incentives using(date, chain)