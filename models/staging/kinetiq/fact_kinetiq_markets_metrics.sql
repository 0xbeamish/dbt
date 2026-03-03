{{
    config(
        materialized="table",
        snowflake_warehouse="KINETIQ_MARKETS",
    )
}}

WITH metrics_by_asset as (
    SELECT 
        date,
        base_asset_clean as symbol,
        SUM(perp_txns) as perp_txns,
        MAX(perp_dau) as perp_dau,
        SUM(fees) as fees,
        SUM(volume) as volume,
        SUM(open_interest) as open_interest,
        MAX(funding_rate) as funding_rate
    FROM {{ ref('fact_hyperliquid_hip3_metrics') }}
    WHERE provider = 'KM'
    GROUP BY 1, 2
)
SELECT 
    metrics_by_asset.date,
    metrics_by_asset.symbol,
    metrics_by_asset.perp_txns,
    metrics_by_asset.perp_dau,
    metrics_by_asset.fees as perp_fees,
    metrics_by_asset.volume as perp_volume,
    metrics_by_asset.open_interest as open_interest,
    metrics_by_asset.funding_rate as funding_rate
FROM metrics_by_asset
