{{
    config(
        materialized='incremental',
        snowflake_warehouse='CURVANCE',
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
Curvance Protocol Metrics
- Curvance is a DeFi lending protocol on Monad
- TVL = Pool available liquidity (deposits - borrowed), NOT totalAssets
  Note: We exclude borrowed amounts to avoid double-counting. This matches DeFiLlama's methodology.
- Note: Curvance does not have a CoinGecko token yet, so no market data
*/

WITH tvl_data AS (
    SELECT
        date,
        SUM(tvl) AS tvl
    FROM {{ ref('fact_curvance_monad_tvl') }}
    GROUP BY date
)

, date_spine AS (
    {{ custom_date_spine(
        ctes_list=[
            'tvl_data'
        ]
    )}}
)

SELECT
    date_spine.date
    , 'curvance' AS app
    , 'DeFi' AS category

    -- Usage Metrics (Native On-Chain TVL)
    , tvl_data.tvl

FROM date_spine
LEFT JOIN tvl_data USING (date)
WHERE tvl_data.tvl IS NOT NULL
