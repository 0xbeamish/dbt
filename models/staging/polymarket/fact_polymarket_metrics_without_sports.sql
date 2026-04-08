{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET",
    )
}}

WITH v AS (
    SELECT date, SUM(spot_volume) AS spot_volume
    FROM {{ ref("fact_polymarket_volume_by_category") }}
    WHERE category != 'Sports'
    GROUP BY 1
),
o AS (
    SELECT date, SUM(open_interest) AS open_interest
    FROM {{ ref("fact_polymarket_oi_by_category") }}
    WHERE category != 'Sports'
    GROUP BY 1
)
SELECT
    COALESCE(v.date, o.date) AS date,
    v.spot_volume,
    o.open_interest
FROM v
FULL OUTER JOIN o USING (date)
