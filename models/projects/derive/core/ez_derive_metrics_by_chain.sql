{{
    config(
        materialized='table',
        snowflake_warehouse='OPTIMISM_TVL_WH',
        database='derive',
        schema='core',
        alias='ez_metrics_by_chain',
        tags=['ez_metrics', 'ai_agent_enabled']
    )
}}

/*
Derive TVL by Chain - Native On-Chain TVL
- Data source: On-chain vault balances via forward_filled_address_balances macro
- 15 vault addresses: 8 current + 7 legacy (from DeFiLlama adapter)
- Target TVL: ~$22M (Optimism only)
- Previous approach (DeFiLlama) was showing ~$71M (total across all chains)
*/

WITH derive_tvl AS (
    SELECT
        date,
        SUM(balance) AS tvl
    FROM {{ ref('fact_derive_optimism_tvl') }}
    GROUP BY date
)

, derive_market_data AS (
    {{ get_coingecko_metrics('derive') }}
)

SELECT
    derive_tvl.date
    , 'derive' AS artemis_id
    , 'optimism' AS chain

    -- Market Metrics
    , derive_market_data.price
    , derive_market_data.market_cap
    , derive_market_data.fdmc
    , derive_market_data.token_volume

    -- Usage Metrics (Native On-Chain TVL)
    , derive_tvl.tvl

    -- Other Metrics
    , derive_market_data.token_turnover_circulating
    , derive_market_data.token_turnover_fdv
FROM derive_tvl
LEFT JOIN derive_market_data USING (date)
WHERE derive_tvl.date < TO_DATE(SYSDATE())
