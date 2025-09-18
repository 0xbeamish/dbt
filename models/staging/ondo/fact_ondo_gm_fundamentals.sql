{{
    config(
        materialized="table",
        snowflake_warehouse="ONDO"
    )
}}

WITH date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2025-07-17' AND date < to_date(sysdate())
)

, tvl AS (
    SELECT 
        date 
        , SUM(tvl) AS tvl
    FROM {{ ref("fact_ondo_gm_tvl") }}
    GROUP BY 1
)

, fundamentals AS (
    SELECT 
        DATE_TRUNC(DAY, block_timestamp) AS date 
        , SUM(volume_usd) AS spot_volume 
        , COUNT(DISTINCT(execution_id)) AS spot_txns
        , COUNT(DISTINCT(origin_from_address)) AS spot_dau
    FROM {{ ref("fact_ondo_gm_stock_trades") }}
    GROUP BY 1
)

SELECT 
    ds.date 
    , tvl.tvl
    , COALESCE(fundamentals.spot_volume, 0) AS spot_volume
    , COALESCE(fundamentals.spot_dau, 0) AS spot_dau
    , COALESCE(fundamentals.spot_txns, 0) AS spot_txns
FROM date_spine ds
LEFT JOIN tvl USING (date)
LEFT JOIN fundamentals USING (date)