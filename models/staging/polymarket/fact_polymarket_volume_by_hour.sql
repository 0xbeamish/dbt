{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        unique_key=["date", "hour"],
        incremental_strategy="merge"
    )
}}

-- Hour-of-day (UTC) volume rollup. Pre-aggregated for the volume-by-hour
-- chart on the Polymarket analytics deep-dive. Standalone fact rather than
-- an ez_*_metrics_by_* table because the chart sums across the date window
-- to produce 24 buckets, which doesn't fit the dimension framework's
-- time-series shape (and its top-N cap drops hours into 'Other').
SELECT
    CAST(trade_timestamp AS DATE) AS date,
    HOUR(trade_timestamp) AS hour,
    SUM(volume) AS spot_volume,
    COUNT(*) AS spot_txns
FROM {{ ref("fact_polymarket_trades") }}
WHERE trade_timestamp IS NOT NULL
  AND volume IS NOT NULL
{% if is_incremental() %}
  AND CAST(trade_timestamp AS DATE) >=
      (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
GROUP BY 1, 2
