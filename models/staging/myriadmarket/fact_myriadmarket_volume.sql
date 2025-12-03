{{
    config(
        materialized="table",
        snowflake_warehouse="MYRIADMARKET",
    )
}}

WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date
    FROM {{ source('PROD_LANDING', 'raw_myriadmarket_volume') }}
),
flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(SPLIT_PART(f.value:"day"::string, ' ', 1)) AS date,
        f.value:"USD Volume"::STRING AS volume
    FROM {{ source('PROD_LANDING', 'raw_myriadmarket_volume') }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    f.date,
    f.volume
FROM flattened_json f