{{
    config(
        materialized='incremental',
        snowflake_warehouse='GEARBOX',
        database='RESULTS',
        schema='EZ_METRICS',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var('backfill_columns', []),
        merge_exclude_columns=['created_on'] if not var('backfill_columns', []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=['ez_metrics', 'production']
    )
}}

/*
Gearbox Protocol Metrics
- Gearbox V3 is a leveraged DeFi protocol
- TVL = Pool available liquidity (deposits - borrowed)
  Note: We exclude Credit Account collateral to avoid double-counting borrowed funds
- CoinGecko token: gearbox (GEAR)
*/

WITH tvl_data AS (
    SELECT
        date,
        SUM(tvl) AS tvl
    FROM {{ ref('fact_gearbox_monad_tvl') }}
    GROUP BY date
)

, market_data AS (
    {{ get_coingecko_metrics('gearbox') }}
)

, date_spine AS (
    {{ custom_date_spine(
        ctes_list=[
            'tvl_data',
            'market_data'
        ]
    )}}
)

SELECT
    date_spine.date
    , 'gearbox' AS app
    , 'DeFi' AS category

    -- Market Metrics
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Metrics (Native On-Chain TVL)
    , tvl_data.tvl

    -- Other Metrics
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

FROM date_spine
LEFT JOIN tvl_data USING (date)
LEFT JOIN market_data USING (date)
WHERE tvl_data.tvl IS NOT NULL
