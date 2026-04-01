{{
    config(
        materialized="table",
        snowflake_warehouse="UNISWAP_SM",
        database="uniswap",
        schema="core",
        alias="ez_metrics_by_pool",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    trading_volume_pool as (
        SELECT * FROM {{ ref('fact_uniswap_v2_ethereum_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v2_base_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_arbitrum_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_avalanche_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_base_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_bsc_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_ethereum_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_optimism_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_polygon_trading_vol_fees_traders_by_pool') }}
    ),
    tvl_by_pool as (
        SELECT * FROM {{ ref('fact_uniswap_v2_ethereum_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v2_base_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_arbitrum_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_avalanche_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_base_tvl_by_pool') }}
        UNION ALL        SELECT * FROM {{ ref('fact_uniswap_v3_bsc_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_ethereum_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_optimism_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_polygon_tvl_by_pool') }}
    )
    , all_data as (
        SELECT date, chain, version, pool FROM tvl_by_pool
        UNION
        SELECT date, chain, version, pool FROM trading_volume_pool
    )
    , date_spine as (
        SELECT date_spine.date, dimensions.chain, dimensions.version, dimensions.pool
        FROM {{ ref('dim_date_spine') }} date_spine
        CROSS JOIN (SELECT DISTINCT chain, version, pool FROM all_data) dimensions
        WHERE
            date_spine.date >= (SELECT MIN(date) FROM all_data)
            AND date_spine.date < TO_DATE(SYSDATE())
    )
select
    date_spine.date
    , 'uniswap' as artemis_id
    , date_spine.pool

    --Usage Data
    , trading_volume_pool.unique_traders as spot_dau
    , trading_volume_pool.unique_traders as dau
    , tvl_by_pool.tvl as tvl
    , trading_volume_pool.trading_volume as spot_volume

    --Fee Data
    , trading_volume_pool.trading_fees as spot_fees
    , trading_volume_pool.trading_fees as fees

    --Fee Allocation
    , trading_volume_pool.lp_fee_allocation as lp_fee_allocation

    --Financial Statements
    , trading_volume_pool.revenue as revenue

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
