{{
    config(
        materialized="table",
        snowflake_warehouse="UNISWAP_SM",
        database="uniswap",
        schema="core",
        alias="ez_metrics_by_bucket",
        tags=["ez_metrics"],
    )
}}

-- Uniswap Metrics by pool TVL Bucket

with
    trading_volume_by_pool as (
        SELECT * FROM {{ ref('fact_uniswap_v2_ethereum_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_arbitrum_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_avalanche_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_base_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_blast_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_bsc_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_ethereum_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_optimism_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_polygon_trading_vol_fees_traders_by_pool') }}
    )
    , tvl_by_pool as (
        SELECT * FROM {{ ref('fact_uniswap_v2_ethereum_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_arbitrum_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_avalanche_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_base_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_blast_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_bsc_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_ethereum_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_optimism_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_polygon_tvl_by_pool') }}
    )
    , joined as (
        select
            tvl_by_pool.date,
            tvl_by_pool.version,
            case
                when tvl_by_pool.tvl < 1e6 then tvl_by_pool.version || ', 0 to 1MM'
                when tvl_by_pool.tvl < 1e7 then tvl_by_pool.version || ', 1MM to 10MM'
                when tvl_by_pool.tvl < 1e8 then tvl_by_pool.version || ', 10MM to 100MM'
                when tvl_by_pool.tvl < 1e9 then tvl_by_pool.version || ', 100MM to 1B'
                when tvl_by_pool.tvl < 1e10 then tvl_by_pool.version || ', 1B to 10B'
                else tvl_by_pool.version || ', 10B+'
            end as tvl_bucket,
            sum(tvl_by_pool.tvl) as tvl,
            sum(trading_volume_by_pool.unique_traders) as unique_traders,
            sum(trading_volume_by_pool.trading_volume) as trading_volume,
            sum(trading_volume_by_pool.trading_fees) as trading_fees,
            sum(trading_volume_by_pool.lp_fee_allocation) as lp_fee_allocation,
            sum(trading_volume_by_pool.revenue) as revenue
        from tvl_by_pool
        left join trading_volume_by_pool using(date, chain, version, pool)
        group by 1, 2, 3
    )
    , bucket_data as (
        select
            date,
            version,
            tvl_bucket as bucket,
            tvl,
            unique_traders as spot_dau,
            trading_volume as spot_volume,
            trading_fees as spot_fees,
            lp_fee_allocation,
            revenue,
            trading_fees as fees
        from joined
    )
    , date_spine as (
        select
            d.date
            , dims.version
            , dims.bucket
        from {{ ref('dim_date_spine') }} d
        cross join (select distinct version, bucket from bucket_data) dims
        where d.date >= (select min(date) from bucket_data)
        and d.date < to_date(sysdate())
    )

select
    date_spine.date
    , date_spine.version
    , date_spine.bucket
    , bucket_data.tvl
    , bucket_data.spot_dau
    , bucket_data.spot_volume
    , bucket_data.spot_fees
    , bucket_data.lp_fee_allocation
    , bucket_data.revenue
    , bucket_data.fees
from date_spine
left join bucket_data using (date, version, bucket)
