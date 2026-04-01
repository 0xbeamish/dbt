{{
    config(
        materialized="table",
        snowflake_warehouse="UNISWAP_SM",
        database="uniswap",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}


WITH
    fees_cte as (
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
    )
    , fees_agg as(
        SELECT
            date
            , chain
            , token_fee_amount_native_symbol as token

            , SUM(token_fee_amount_native) as fees_native
            , SUM(trading_fees) as spot_fees

            , SUM(revenue) as revenue
            , SUM(revenue_native) as revenue_native

            , SUM(lp_fee_allocation) as lp_fee_allocation
            , SUM(lp_fee_allocation_native) as lp_fee_allocation_native
        FROM fees_cte
        GROUP BY 1, 2, 3
    )
    , token_incentives_cte as (
        SELECT
            date
            , 'ethereum' as chain
            , token
            , token_incentives_native
            , token_incentives_usd
        FROM {{ ref('fact_uniswap_token_incentives') }}
    )
    , treasury_cte AS(
        SELECT
            date
            , 'ethereum' as chain
            , token
            , sum(treasury_native) as treasury_value
        FROM {{ ref('fact_uniswap_treasury_by_token') }}
        GROUP BY 1, 2, 3
    )
    , treasury_native_cte AS(
        SELECT
            date
            , 'ethereum' as chain
            , token
            , sum(treasury_native) as treasury_native_value
        FROM {{ ref('fact_uniswap_treasury_by_token') }}
        WHERE token = 'UNI'
        GROUP BY 1, 2, 3
    )
    , net_treasury_cte AS(
        SELECT
            date
            , 'ethereum' as chain
            , token
            , sum(treasury_native) as net_treasury_value
        FROM {{ ref('fact_uniswap_treasury_by_token') }}
        WHERE token <> 'UNI'
        GROUP BY 1, 2, 3
    )
    , tvl_cte AS (
        SELECT * FROM {{ ref('fact_uniswap_bsc_tvl_by_token') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_base_tvl_by_token') }}
        UNION ALL        SELECT * FROM {{ ref('fact_uniswap_polygon_tvl_by_token') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_ethereum_tvl_by_token') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_arbitrum_tvl_by_token') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_optimism_tvl_by_token') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_avalanche_tvl_by_token') }}
    )
    , tvl_agg as(
        SELECT
            date,
            chain,
            token,
            SUM(tvl_native) as tvl
        FROM
            tvl_cte
        GROUP BY 1,2,3
    )
    , all_data as (
        SELECT date, chain, token FROM fees_agg
        UNION
        SELECT date, chain, token FROM token_incentives_cte
        UNION
        SELECT date, chain, token FROM treasury_cte
        UNION
        SELECT date, chain, token FROM tvl_agg
    )
    , date_spine as (
        SELECT date_spine.date, dimensions.chain, dimensions.token
        FROM {{ ref('dim_date_spine') }} date_spine
        CROSS JOIN (SELECT DISTINCT chain, token FROM all_data) dimensions
        WHERE date_spine.date >= (SELECT MIN(date) FROM all_data)
        and date_spine.date < to_date(sysdate())
    )
SELECT
    date_spine.date
    , 'uniswap' as artemis_id
    , upper(date_spine.token) as token

    --Usage Data
    , tvl_agg.tvl

    --Fee Data
    , fees_agg.fees_native
    , fees_agg.spot_fees
    , fees_agg.spot_fees as fees

    --Fee Allocation
    , fees_agg.lp_fee_allocation as lp_fee_allocation
    , fees_agg.lp_fee_allocation_native as lp_fee_allocation_native

    --Financial Statements
    , fees_agg.revenue_native as revenue_native
    , fees_agg.revenue as revenue
    , coalesce(token_incentives_cte.token_incentives_usd, 0) as token_incentives
    , 0 as operating_expenses
    , coalesce(fees_agg.revenue, 0) - coalesce(token_incentives_cte.token_incentives_usd, 0) as earnings

    --Treasury Data
    , treasury_native_cte.treasury_native_value as treasury
    , net_treasury_cte.net_treasury_value as net_treasury
    , treasury_native_cte.treasury_native_value as own_token_treasury_native

FROM date_spine
LEFT JOIN fees_agg ON date_spine.date = fees_agg.date AND date_spine.chain = fees_agg.chain AND date_spine.token = fees_agg.token
LEFT JOIN token_incentives_cte ON date_spine.date = token_incentives_cte.date AND date_spine.chain = token_incentives_cte.chain AND date_spine.token = token_incentives_cte.token
LEFT JOIN treasury_native_cte ON date_spine.date = treasury_native_cte.date AND date_spine.chain = treasury_native_cte.chain AND date_spine.token = treasury_native_cte.token
LEFT JOIN treasury_cte ON date_spine.date = treasury_cte.date AND date_spine.chain = treasury_cte.chain AND date_spine.token = treasury_cte.token
LEFT JOIN net_treasury_cte ON date_spine.date = net_treasury_cte.date AND date_spine.chain = net_treasury_cte.chain AND date_spine.token = net_treasury_cte.token
LEFT JOIN tvl_agg ON date_spine.date = tvl_agg.date AND date_spine.chain = tvl_agg.chain AND date_spine.token = tvl_agg.token
where date_spine.token is not null
    and {{ filter_null_metrics(['fees_agg', 'token_incentives_cte', 'treasury_native_cte', 'treasury_cte', 'net_treasury_cte', 'tvl_agg']) }}
order by 1 desc
