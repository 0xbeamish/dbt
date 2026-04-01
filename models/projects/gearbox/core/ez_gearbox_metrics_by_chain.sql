{{
    config(
        materialized='table',
        snowflake_warehouse='GEARBOX',
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=['ez_metrics', 'production']
    )
}}

/*
Gearbox Protocol Metrics by Chain
- Gearbox V3 is a leveraged DeFi protocol currently deployed on Monad
- TVL = Pool available liquidity (deposits - borrowed)
  Note: We exclude Credit Account collateral to avoid double-counting borrowed funds
- CoinGecko token: gearbox (GEAR)
*/

WITH tvl_data AS (
    SELECT
        date,
        chain,
        SUM(tvl) AS tvl
    FROM {{ ref('fact_gearbox_monad_tvl') }}
    GROUP BY date, chain
)

, market_data AS (
    {{ get_coingecko_metrics('gearbox') }}
)

, date_spine AS (
    {{ custom_date_spine(
        ctes_list=[
            'tvl_data'
        ],
        column_name='chain'
    )}}
)

SELECT
    date_spine.date
    , 'gearbox' AS artemis_id
    , date_spine.chain

    -- Market Metrics
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Metrics (Native On-Chain TVL)
    , tvl_data.tvl

FROM date_spine
LEFT JOIN tvl_data USING (date, chain)
LEFT JOIN market_data USING (date)
WHERE tvl_data.tvl IS NOT NULL
