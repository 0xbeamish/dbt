{{
    config(
        materialized='table',
        snowflake_warehouse='UNISWAP_SM',
        database='UNISWAP',
        schema='core',
        tags=["ez_metrics"],
        alias='ez_metrics_by_version'
    )
}}

with v4_metrics as (
    select 
        date,
        4 as version,
        volume as spot_volume,
        fees,
        dau,
        tvl,
        0 as revenue,
        fees as lp_fee_allocation
    from {{ ref('fact_uniswap_v4_metrics') }}
),

trading_volume_by_pool_v2 as (
    select * from {{ ref('fact_uniswap_v2_ethereum_trading_vol_fees_traders_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v2_base_trading_vol_fees_traders_by_pool') }}
),
trading_metrics_v2 as (
    select
        date,
        sum(trading_volume) as spot_volume,
        sum(trading_fees)   as fees,
        sum(unique_traders) as dau,
        sum(revenue) as revenue,
        sum(lp_fee_allocation) as lp_fee_allocation
    from trading_volume_by_pool_v2
    group by 1
),

trading_volume_by_pool_v3 as (
    select * from {{ ref('fact_uniswap_v3_arbitrum_trading_vol_fees_traders_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_avalanche_trading_vol_fees_traders_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_base_trading_vol_fees_traders_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_blast_trading_vol_fees_traders_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_bsc_trading_vol_fees_traders_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_ethereum_trading_vol_fees_traders_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_optimism_trading_vol_fees_traders_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_polygon_trading_vol_fees_traders_by_pool') }}
),
trading_metrics_v3 as (
    select
        date,
        sum(trading_volume) as spot_volume,
        sum(trading_fees)   as fees,
        sum(unique_traders) as dau,
        sum(revenue) as revenue,
        sum(lp_fee_allocation) as lp_fee_allocation
    from trading_volume_by_pool_v3
    group by 1
),

tvl_by_pool_v2 as (
    select * from {{ ref('fact_uniswap_v2_ethereum_tvl_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v2_base_tvl_by_pool') }}
),
tvl_v2_by_date as (
    select
        date,
        sum(tvl) as tvl
    from tvl_by_pool_v2
    group by 1
),

tvl_by_pool_v3 as (
    select * from {{ ref('fact_uniswap_v3_arbitrum_tvl_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_avalanche_tvl_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_base_tvl_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_blast_tvl_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_bsc_tvl_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_ethereum_tvl_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_optimism_tvl_by_pool') }}
    union all
    select * from {{ ref('fact_uniswap_v3_polygon_tvl_by_pool') }}
),
tvl_v3_by_date as (
    select
        date,
        sum(tvl) as tvl
    from tvl_by_pool_v3
    group by 1
),

v2_metrics as (
    select
        tm.date,
        2 as version,
        tm.spot_volume,
        tm.fees,
        tm.dau,
        tm.revenue,
        tm.lp_fee_allocation,
        coalesce(tv.tvl, 0) as tvl
    from trading_metrics_v2 tm
    left join tvl_v2_by_date tv using(date)
),

v3_metrics as (
    select
        tm.date,
        3 as version,
        tm.spot_volume,
        tm.fees,
        tm.dau,
        tm.revenue,
        tm.lp_fee_allocation,
        coalesce(tv.tvl, 0) as tvl
    from trading_metrics_v3 tm
    left join tvl_v3_by_date tv using(date)
),

metrics_union as (
    select * from v2_metrics
    union all
    select * from v3_metrics
    union all
    select * from v4_metrics
)

select 
    date,
    version::string as version,
    spot_volume,
    fees as spot_fees,
    dau as spot_dau,
    tvl,
    revenue,
    lp_fee_allocation
from metrics_union
where date < to_date(sysdate())
order by 1 desc, 2