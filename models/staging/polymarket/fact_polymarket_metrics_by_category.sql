{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        unique_key=["date", "category"],
        incremental_strategy="merge"
    )
}}

SELECT
    COALESCE(v.date, o.date) AS date,
    COALESCE(v.category, o.category) AS category,
    v.spot_volume,
    o.open_interest
FROM {{ ref("fact_polymarket_volume_by_category") }} v
FULL OUTER JOIN {{ ref("fact_polymarket_oi_by_category") }} o
    ON v.date = o.date AND v.category = o.category
{% if is_incremental() %}
WHERE COALESCE(v.date, o.date) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
