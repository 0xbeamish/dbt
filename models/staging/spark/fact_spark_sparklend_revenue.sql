{{config(
    materialized = 'table',
    snowflake_warehouse = 'SPARK'
)}}


WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date
    FROM {{ source('PROD_LANDING', 'raw_spark_sparklend_revenue') }}
),
flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(SPLIT_PART(f.value:dt::string, ' ', 1)) AS date,
        f.value:revenue::NUMBER AS revenue
    FROM {{ source('PROD_LANDING', 'raw_spark_sparklend_revenue') }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    f.date,
    f.revenue
FROM flattened_json f