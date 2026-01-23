{{
    config(
        materialized="table",
        snowflake_warehouse="UNISWAP_SM",
        database="uniswap",
        schema="core",
        alias="ez_metrics_by_fee_tier",
        tags=["ez_metrics"],
    )
}}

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
            trading_volume_by_pool.date,
            trading_volume_by_pool.chain,
            trading_volume_by_pool.version,
            trading_volume_by_pool.fee_percent::string as fee_tier,
            trading_volume_by_pool.pool,
            trading_volume_by_pool.unique_traders,
            trading_volume_by_pool.trading_volume,
            trading_volume_by_pool.trading_fees,
            trading_volume_by_pool.lp_fee_allocation,
            trading_volume_by_pool.revenue,
            tvl_by_pool.tvl
        from trading_volume_by_pool
        left join tvl_by_pool using(date, chain, version, pool)
    )
    , fee_tier_data as (
        SELECT
            joined.date::date as date,
            joined.fee_tier as fee_tier,
            sum(joined.unique_traders) as spot_dau,
            sum(joined.trading_volume) as spot_volume,
            sum(joined.trading_fees) as spot_fees,
            sum(joined.trading_fees) as fees,
            sum(joined.lp_fee_allocation) as lp_fee_allocation,
            sum(joined.revenue) as revenue,
            sum(joined.tvl) as tvl
        FROM joined
        GROUP BY 1, 2
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=['fee_tier_data'], column_name='fee_tier') }}
    )

select
    date_spine.date
    , date_spine.fee_tier
    , fee_tier_data.spot_dau
    , fee_tier_data.spot_volume
    , fee_tier_data.spot_fees
    , fee_tier_data.fees
    , fee_tier_data.lp_fee_allocation
    , fee_tier_data.revenue
    , fee_tier_data.tvl
from date_spine
left join fee_tier_data using (date, fee_tier)
