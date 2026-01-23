{{
    config(
        materialized="table",
        snowflake_warehouse="UNISWAP_SM",
        database="uniswap",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

with
    trading_volume_by_pool as (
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
    , trading_volume_by_chain as (
        select
            trading_volume_by_pool.date,
            trading_volume_by_pool.chain,
            sum(trading_volume_by_pool.trading_volume) as trading_volume,
            sum(trading_volume_by_pool.trading_fees) as trading_fees,
            sum(trading_volume_by_pool.unique_traders) as unique_traders,
            sum(trading_volume_by_pool.lp_fee_allocation) as lp_fee_allocation,
            sum(trading_volume_by_pool.revenue) as revenue,
            sum(trading_volume_by_pool.gas_cost_native) as gas_cost_native,
            sum(trading_volume_by_pool.gas_cost_usd) as gas_cost_usd
        from trading_volume_by_pool
        group by trading_volume_by_pool.date, trading_volume_by_pool.chain
    )
    , token_incentives_cte as (
        SELECT
            date
            , 'ethereum' as chain
            , token_incentives_usd
        FROM {{ ref('fact_uniswap_token_incentives') }}
    )
    , treasury_cte AS(
        SELECT
            date
            , 'ethereum' as chain
            , sum(usd_balance) as treasury_value
        FROM {{ ref('fact_uniswap_treasury_by_token') }}
        GROUP BY 1, 2
    )
    , treasury_native_cte AS(
        SELECT
            date,
            'ethereum' as chain,
            sum(treasury_native) as treasury_native_value,
            sum(usd_balance) as own_token_treasury
        FROM {{ ref('fact_uniswap_treasury_by_token') }}
        WHERE token = 'UNI'
        GROUP BY 1, 2

    )
    , net_treasury_cte AS(
        SELECT
            date
            , 'ethereum' as chain
            , sum(usd_balance) as net_treasury_value
        FROM {{ ref('fact_uniswap_treasury_by_token') }}
        WHERE token <> 'UNI'
        GROUP BY 1, 2
    )
    , tvl_by_pool as (
        SELECT * FROM {{ ref('fact_uniswap_v2_ethereum_tvl_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v2_base_tvl_by_pool') }}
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
    , tvl_v2v3 AS (
        SELECT date, LOWER(chain) AS chain, SUM(tvl) AS tvl
        FROM tvl_by_pool
        GROUP BY 1,2
    )
    , tvl_v4 AS (
        SELECT date, LOWER(chain) AS chain, tvl
        FROM {{ ref('fact_uniswap_v4_tvl') }}
    )
    , tvl_by_chain AS (
        SELECT 
            date, 
            CASE 
                WHEN LOWER(chain) IN ('bsc', 'binance') THEN 'bsc'
                WHEN LOWER(chain) IN ('avalanche_c') THEN 'avalanche'
                WHEN LOWER(chain) = 'world chain' THEN 'worldchain'
                ELSE LOWER(chain)
            END AS chain,
            SUM(tvl) AS tvl
        FROM (
            SELECT * FROM tvl_v2v3
            UNION ALL
            SELECT * FROM tvl_v4
        )
        GROUP BY 1,2
    )
    , metrics_union AS (
        SELECT date, LOWER(chain) AS chain, SUM(trading_volume) AS volume, SUM(trading_fees) AS fees, SUM(unique_traders) AS dau, sum(lp_fee_allocation) as lp_fee_allocation, sum(revenue) as revenue
        FROM trading_volume_by_chain
        GROUP BY 1,2
        UNION ALL
        SELECT date, LOWER(chain) AS chain, SUM(volume) AS volume, SUM(fees) AS fees, SUM(dau) AS dau, SUM(fees) as lp_fee_allocation, 0 as revenue
        FROM {{ ref('fact_uniswap_v4_volume_and_fees') }}
        GROUP BY 1,2
    )
    , metrics_by_chain AS (
        SELECT
            date,
            CASE
                WHEN LOWER(chain) IN ('bsc', 'binance') THEN 'bsc'
                WHEN LOWER(chain) IN ('avalanche_c') THEN 'avalanche'
                WHEN LOWER(chain) = 'world chain' THEN 'worldchain'
                ELSE LOWER(chain)
            END AS chain,
            SUM(volume) AS volume,
            SUM(fees) AS fees,
            SUM(dau) AS dau,
            SUM(lp_fee_allocation) as lp_fee_allocation,
            SUM(revenue) as revenue
        FROM metrics_union
        GROUP BY 1,2
    )
    , date_spine AS (
        {{ custom_date_spine(
            ctes_list=[
                'tvl_by_chain',
                'metrics_by_chain',
                'token_incentives_cte',
                'treasury_cte'
            ],
            column_name='chain'
        ) }}
    )
select
    date_spine.date
    , 'uniswap' as artemis_id
    , date_spine.chain

    --Usage Data
    , metrics_by_chain.dau as spot_dau
    , metrics_by_chain.dau as dau
    , tvl_by_chain.tvl as tvl
    , metrics_by_chain.volume as spot_volume

    --Fee Data
    , metrics_by_chain.fees as spot_fees
    , metrics_by_chain.fees as fees

    --Fee Allocation
    , metrics_by_chain.lp_fee_allocation as lp_fee_allocation

    --Financial Statements
    , metrics_by_chain.revenue as revenue
    , coalesce(token_incentives_usd, 0) as token_incentives
    , 0 as operating_expenses
    , coalesce(revenue, 0) - coalesce(token_incentives_usd, 0) as earnings

    --Treasury Data
    , treasury_value as treasury
    , net_treasury_value as net_treasury
    , own_token_treasury as own_token_treasury

from date_spine
left join tvl_by_chain using(date, chain)
left join token_incentives_cte using(date, chain)
left join treasury_cte using(date, chain)
left join treasury_native_cte using(date, chain)
left join net_treasury_cte using(date, chain)
left join metrics_by_chain using(date, chain)
order by 1 desc