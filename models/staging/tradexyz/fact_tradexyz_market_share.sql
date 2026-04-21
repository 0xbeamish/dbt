{{
    config(
        materialized="table",
        snowflake_warehouse="TRADEXYZ",
    )
}}

-- TradeXYZ market share as a percentage of total Hyperliquid perp volume
WITH xyz_volume AS (
    SELECT
        date
        , SUM(perp_volume) AS xyz_perp_volume
    FROM {{ ref('fact_tradexyz_metrics') }}
    GROUP BY 1
)

, hl_total_volume AS (
    SELECT
        date
        , SUM(trading_volume) AS hl_perp_volume
    FROM {{ ref('fact_hyperliquid_perp_volume') }}
    GROUP BY 1
)

, joined AS (
    SELECT
        x.xyz_perp_volume
        , h.hl_perp_volume
        , COALESCE(x.date, h.date) AS date
    FROM xyz_volume AS x
    FULL OUTER JOIN hl_total_volume AS h
        ON x.date = h.date
    WHERE COALESCE(x.date, h.date) >= '2025-10-13'
)

SELECT
    date
    , xyz_perp_volume
    , hl_perp_volume
    , xyz_perp_volume / NULLIF(hl_perp_volume, 0) AS volume_market_share
    , SUM(xyz_perp_volume) OVER (ORDER BY date) AS cumulative_xyz_volume
    , SUM(hl_perp_volume) OVER (ORDER BY date) AS cumulative_hl_volume
FROM joined
