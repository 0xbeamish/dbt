{{
    config(
        materialized="table",
        snowflake_warehouse="QUICKSWAP",
        database="quickswap",
        schema="core",
        alias="ez_metrics_by_pool",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    trading_volume_pool as (
        select *
        from {{ ref("fact_quickswap_polygon_trading_vol_fees_traders_by_pool") }}
    ),
    tvl_by_pool as (
       select *
       from {{ ref("fact_quickswap_polygon_tvl_by_pool") }}
    )
    , all_data as (
        select date, chain, version, pool, token_0, token_0_symbol, token_1, token_1_symbol from tvl_by_pool
        union
        select date, chain, version, pool, token_0, token_0_symbol, token_1, token_1_symbol from trading_volume_pool
    )
    , date_spine as (
        select date_spine.date, dimensions.chain, dimensions.version, dimensions.pool, dimensions.token_0, dimensions.token_0_symbol, dimensions.token_1, dimensions.token_1_symbol
        from {{ ref('dim_date_spine') }} date_spine
        cross join (select distinct chain, version, pool, token_0, token_0_symbol, token_1, token_1_symbol from all_data) dimensions
        where date_spine.date >= (select min(date) from all_data)
        and date_spine.date < to_date(sysdate())
    )
select
    date_spine.date
    , 'quickswap' as app
    , 'DeFi' as category
    , date_spine.chain
    , date_spine.version
    , date_spine.pool
    , date_spine.token_0
    , date_spine.token_0_symbol
    , date_spine.token_1
    , date_spine.token_1_symbol


    -- Standardized Metrics
    -- Usage/Sector Metrics
    , trading_volume_pool.unique_traders as spot_dau
    , trading_volume_pool.trading_volume as spot_volume
    , tvl_by_pool.tvl

    -- Fee Metrics
    , trading_volume_pool.trading_fees as spot_fees
    , trading_volume_pool.trading_fees as fees
    -- We only track v2 where all fees go to LPs
    , trading_volume_pool.trading_fees as lp_fee_allocation
    , trading_volume_pool.gas_cost_native
    , trading_volume_pool.gas_cost_usd as gas_cost

from date_spine
left join tvl_by_pool
    on date_spine.date = tvl_by_pool.date
    and date_spine.chain = tvl_by_pool.chain
    and date_spine.version = tvl_by_pool.version
    and date_spine.pool = tvl_by_pool.pool
left join trading_volume_pool
    on date_spine.date = trading_volume_pool.date
    and date_spine.chain = trading_volume_pool.chain
    and date_spine.version = trading_volume_pool.version
    and date_spine.pool = trading_volume_pool.pool
where {{ filter_null_metrics(['tvl_by_pool', 'trading_volume_pool']) }}