{{
    config(
        materialized="table",
        snowflake_warehouse="ONDO",
        database="ondo",
        schema="core",
        alias="ez_metrics_by_pool_type",
        tags=["ez_metrics"],
    )
}}

-- This dimension model is comparing primary (on-platform) and secondary(off-platform / defi) stats for Ondo GM tokenized stocks
WITH primary_stats AS (
    SELECT 
        date,
        spot_volume,
        spot_txns,
        spot_dau
    FROM {{ ref("fact_ondo_gm_fundamentals") }}
)

, secondary_stats AS (
    SELECT
        date 
        , spot_volume
        , spot_txns
        , spot_dau
    FROM {{ ref("fact_ondo_trading_volumes") }}
)

SELECT
    date
    , 'ondo_gm' AS pool_type 
    , spot_volume 
    , spot_txns 
    , spot_dau
FROM primary_stats

UNION ALL

SELECT
    date
    , 'dex' AS pool_type 
    , spot_volume 
    , spot_txns 
    , spot_dau
FROM secondary_stats