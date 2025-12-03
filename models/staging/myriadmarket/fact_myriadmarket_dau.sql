{{
    config(
        materialized="table",
        snowflake_warehouse="MYRIADMARKET",
    )
}}

WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date
    FROM {{ source('PROD_LANDING', 'raw_myriadmarket_dau') }}
),
flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(SPLIT_PART(f.value:"Date"::string, ' ', 1)) AS date,
        f.value:"New"::NUMBER + f.value:"Old"::NUMBER AS dau
    FROM {{ source('PROD_LANDING', 'raw_myriadmarket_dau') }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    f.date,
    f.dau
FROM flattened_json f

