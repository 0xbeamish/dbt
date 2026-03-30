{{ config(materialized="incremental", snowflake_warehouse="POLYMARKET", unique_key=["date", "category"]) }}

SELECT
    date,
    category,
    SUM(open_interest) AS open_interest
FROM {{ ref("fact_polymarket_oi_by_market") }}
{% if is_incremental() %}
WHERE date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
GROUP BY 1, 2
ORDER BY 1, 2
