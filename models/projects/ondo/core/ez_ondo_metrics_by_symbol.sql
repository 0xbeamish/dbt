{{
    config(
        materialized='table',
        database='ondo',
        schema='core',
        snowflake_warehouse='ONDO',
        group="ez_metrics",
        tags=['ez_metrics', 'ai_agent_enabled', 'production'],
        alias='ez_metrics_by_symbol',
    )
}}

WITH tvl AS (
    SELECT 
        date 
        , symbol
        , SUM(rwa_supply_usd) AS rwa_supply_usd
    FROM {{ ref("agg_rwa_by_product_and_chain") }}
    WHERE product_type = 'Stock'
        AND issuer_id = 'ondo'
    GROUP BY 1, 2
)

, fundamentals AS (
    SELECT 
        DATE_TRUNC(DAY, block_timestamp) AS date 
        , symbol
        , SUM(volume_usd) AS spot_volume 
        , COUNT(DISTINCT(execution_id)) AS spot_txns
        , COUNT(DISTINCT(origin_from_address)) AS spot_dau
    FROM {{ ref("fact_ondo_gm_stock_trades") }}
    GROUP BY 1, 2 
)

, date_symbol_spine AS (
    SELECT 
        date,
        symbol
    FROM {{ ref("dim_date_spine") }}
    CROSS JOIN (SELECT DISTINCT symbol FROM tvl)
    WHERE date >= (SELECT MIN(date) FROM tvl)
    AND date < to_date(sysdate())
)

SELECT 
    ds.date 
    , ds.symbol AS symbol
    , COALESCE(t.rwa_supply_usd, 0) AS tokenized_market_cap
    , COALESCE(f.spot_volume, 0) AS spot_volume
    , COALESCE(f.spot_txns, 0) AS spot_txns
    , COALESCE(f.spot_dau, 0) AS spot_dau
FROM date_symbol_spine ds
LEFT JOIN tvl t USING (date, symbol)
LEFT JOIN fundamentals f USING (date, symbol)