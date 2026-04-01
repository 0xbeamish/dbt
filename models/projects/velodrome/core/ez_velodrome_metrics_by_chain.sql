{{
    config(
        materialized='table',
        snowflake_warehouse='OPTIMISM_TVL_WH',
        database='velodrome',
        schema='core',
        alias='ez_metrics_by_chain',
        group="ez_metrics",
        tags=['ez_metrics', 'ai_agent_enabled', 'production']
    )
}}

/*
Velodrome TVL by Chain - Native On-Chain TVL
- Data source: On-chain pool balances via forward_filled_address_balances macro
- Pool addresses extracted from V1 and V2 factory events
- Target TVL: ~$31M (Optimism only)
- Previous approach (DeFiLlama) was showing ~$47M (total across all chains)
*/

WITH velodrome_tvl AS (
    SELECT
        date,
        SUM(balance) AS tvl
    FROM {{ ref('fact_velodrome_optimism_tvl') }}
    GROUP BY date
)

, velodrome_market_data AS (
    {{ get_coingecko_metrics('velodrome-finance') }}
)

SELECT
    velodrome_tvl.date
    , 'velodrome' AS artemis_id
    , 'optimism' AS chain

    -- Market Metrics
    , velodrome_market_data.price
    , velodrome_market_data.market_cap
    , velodrome_market_data.fdmc
    , velodrome_market_data.token_volume

    -- Usage Metrics (Native On-Chain TVL)
    , velodrome_tvl.tvl

    -- Other Metrics
    , velodrome_market_data.token_turnover_circulating
    , velodrome_market_data.token_turnover_fdv
FROM velodrome_tvl
LEFT JOIN velodrome_market_data USING (date)
WHERE velodrome_tvl.date < TO_DATE(SYSDATE())
