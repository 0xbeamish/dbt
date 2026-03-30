{{ config(materialized="incremental", snowflake_warehouse="POLYMARKET", unique_key=["date", "category"]) }}

SELECT
    date,
    category,
    SUM(spot_volume) AS spot_volume,
    SUM(num_trades) AS num_trades
FROM {{ ref("fact_polymarket_volume_by_market") }}
{% if is_incremental() %}
WHERE date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
GROUP BY 1, 2
ORDER BY 1, 2
