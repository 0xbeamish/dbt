{{
    config(
        materialized="table",
        snowflake_warehouse="LIMITLESS",
    )
}}

WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date
    FROM {{ source('PROD_LANDING', 'raw_limitless_volume') }}
),
flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(SPLIT_PART(f.value:"Day"::string, ' ', 1)) AS date,
        f.value:"Volume"::STRING AS volume
    FROM {{ source('PROD_LANDING', 'raw_limitless_volume') }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    f.date,
    f.volume
FROM flattened_json f

