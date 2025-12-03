{{
    config(
        materialized="table",
        snowflake_warehouse="LIMITLESS",
    )
}}

WITH volume AS (
    SELECT 
        date,
        volume
    FROM {{ ref('fact_limitless_volume') }}
),
oi AS (
    SELECT 
        date,
        open_interest
    FROM {{ ref('fact_limitless_oi') }}
),
dau AS (
    SELECT 
        date,
        dau
    FROM {{ ref('fact_limitless_dau') }}
),
date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE date BETWEEN (SELECT MIN(date) FROM volume) AND TO_DATE(SYSDATE())
)
SELECT
    ds.date,
    v.volume,
    o.open_interest,
    dau.dau
FROM date_spine ds
LEFT JOIN volume v USING(date)
LEFT JOIN oi o USING(date)
LEFT JOIN dau USING(date)
ORDER BY ds.date

