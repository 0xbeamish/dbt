{{
    config(
        materialized="table",
        snowflake_warehouse="TRADEXYZ",
    )
}}

WITH OI as (
    SELECT 
        date,
        SPLIT_PART(symbol, ':', 2) AS symbol,
        MAX(open_interest) as open_interest,
        MAX(funding_rate) as funding_rate
    FROM {{ ref('fact_hyperliquid_oi_and_funding_custom_dexs') }}
    WHERE symbol ILIKE '%xyz%'
    group by 1, 2
),
metrics_by_asset as (
    SELECT 
        date,
        base_asset_clean as symbol,
        SUM(perp_txns) as perp_txns,
        MAX(perp_dau) as perp_dau,
        SUM(fees) as fees,
        SUM(volume) as volume
    FROM {{ ref('fact_hyperliquid_hip3_metrics') }}
    WHERE provider = 'XYZ'
    GROUP BY 1, 2
)
SELECT 
    metrics_by_asset.date,
    metrics_by_asset.symbol,
    metrics_by_asset.perp_txns,
    metrics_by_asset.perp_dau,
    metrics_by_asset.fees as perp_fees,
    metrics_by_asset.volume as perp_volume,
    open_interest as open_interest,
    funding_rate as funding_rate
FROM metrics_by_asset
LEFT JOIN OI ON OI.date = metrics_by_asset.date AND OI.symbol = metrics_by_asset.symbol
