{{
    config(
        materialized="table",
        snowflake_warehouse="BLACKHOLE",
    )
}}

WITH max_date AS (
    SELECT
        MAX(extraction_date) AS extraction_date
    FROM {{ source('PROD_LANDING', 'raw_blackhole_volume') }}
),

flattened_json AS (
    SELECT
        DATE(TRY_TO_TIMESTAMP(d.value:"block_date"::STRING)) AS date,
        d.value:"Volume"::FLOAT AS volume
    FROM {{ source('PROD_LANDING', 'raw_blackhole_volume') }} t,
         LATERAL FLATTEN(input => TRY_PARSE_JSON(t.SOURCE_JSON)) d
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)

SELECT
    date::date as date,
    SUM(volume) AS volume
FROM flattened_json
GROUP BY date
ORDER BY date

