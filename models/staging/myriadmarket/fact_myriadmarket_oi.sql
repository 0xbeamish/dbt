{{
    config(
        materialized="table",
        snowflake_warehouse="MYRIADMARKET",
    )
}}

WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date
    FROM {{ source('PROD_LANDING', 'raw_myriadmarket_oi') }}
),
flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(SPLIT_PART(f.value:"hour"::string, ' ', 1)) AS date,
        f.value:"Open Interest"::NUMBER AS open_interest
    FROM {{ source('PROD_LANDING', 'raw_myriadmarket_oi') }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    f.date,
    MAX(f.open_interest) as open_interest
FROM flattened_json f
group by 1
