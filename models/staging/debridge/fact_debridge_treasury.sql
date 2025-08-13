{{ config(snowflake_warehouse="DEBRIDGE", materialized="table") }}


WITH src AS (
    SELECT
        EXTRACTION_DATE,
        PARSE_JSON(SOURCE_JSON):data AS j
    FROM {{ source("PROD_LANDING", "raw_debridge_treasury_value") }}
),
points AS (
    SELECT
        TO_DATE(e.value:date::string)  AS treasury_date,
        e.value:totalUsd::float        AS total_usd,
        EXTRACTION_DATE
    FROM src,
         LATERAL FLATTEN(input => j) e
),
latest_per_day AS (
    SELECT
        treasury_date,
        total_usd,
        ROW_NUMBER() OVER (PARTITION BY treasury_date ORDER BY EXTRACTION_DATE DESC) AS rn
    FROM points
),
deduped AS (
    SELECT
        treasury_date,
        total_usd
    FROM latest_per_day
    WHERE rn = 1
),
date_spine AS (
    SELECT
        DATEADD(day, ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1,
                (SELECT MIN(treasury_date) FROM deduped)) AS treasury_date
    FROM TABLE(GENERATOR(ROWCOUNT => 10000))
    QUALIFY treasury_date <= (SELECT MAX(treasury_date) FROM deduped)
),
joined AS (
    SELECT
        ds.treasury_date,
        COALESCE(d.total_usd, 0) AS total_usd
    FROM date_spine ds
    LEFT JOIN deduped d
        ON ds.treasury_date = d.treasury_date
),
filled AS (
    SELECT
        treasury_date as date,
        CASE 
            WHEN total_usd = 0 THEN 
                LAST_VALUE(NULLIF(total_usd, 0)) IGNORE NULLS 
                OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
            ELSE total_usd
        END AS total_usd_filled
    FROM joined
)
SELECT *
FROM filled
ORDER BY date