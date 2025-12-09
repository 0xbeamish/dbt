{{
    config(
        materialized="table",
        snowflake_warehouse="BLACKHOLE",
    )
}}

WITH max_date AS (
    SELECT
        MAX(extraction_date) AS extraction_date
    FROM {{ source('PROD_LANDING', 'raw_blackhole_fees') }}
),

flattened_json AS (
    SELECT
        DATE(d.value:"day"::TIMESTAMP) AS date,
        d.value:"fees"::FLOAT AS fees
    FROM {{ source('PROD_LANDING', 'raw_blackhole_fees') }} t,
         LATERAL FLATTEN(input => TRY_PARSE_JSON(t.SOURCE_JSON)) d
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)

SELECT
    date,
    SUM(fees) AS fees
FROM flattened_json
GROUP BY date
ORDER BY date

