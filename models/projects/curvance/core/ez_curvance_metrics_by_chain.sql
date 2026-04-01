{{
    config(
        materialized='table',
        snowflake_warehouse='CURVANCE',
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=['ez_metrics', 'production']
    )
}}

/*
Curvance Protocol Metrics by Chain
- Curvance is a DeFi lending protocol currently deployed on Monad
- TVL = Total deposits across all lending pools (totalAssets from cToken vaults)
- Note: Curvance does not have a CoinGecko token yet, so no market data
*/

WITH tvl_data AS (
    SELECT
        date,
        chain,
        SUM(tvl) AS tvl
    FROM {{ ref('fact_curvance_monad_tvl') }}
    GROUP BY date, chain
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
    , 'curvance' AS artemis_id
    , date_spine.chain

    -- Usage Metrics (Native On-Chain TVL)
    , tvl_data.tvl

FROM date_spine
LEFT JOIN tvl_data USING (date, chain)
WHERE tvl_data.tvl IS NOT NULL
