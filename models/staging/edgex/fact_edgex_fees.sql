{{
    config(
        materialized="table",
        snowflake_warehouse="EDGEX",
    )
}}

WITH raw AS (
    SELECT PARSE_JSON(SOURCE_JSON) AS j
    FROM {{ source("PROD_LANDING", "raw_edgex_fees") }}
    QUALIFY ROW_NUMBER() OVER (ORDER BY extraction_date DESC) = 1
),
flattened AS (
    SELECT 
        TO_DATE(TO_TIMESTAMP_NTZ(f.value:"dayTimestamp"::number / 1000)) AS date,
        f.value:"fee"::float AS fees,
        f.value:"revenue"::float AS revenue
    FROM raw,
         LATERAL FLATTEN(input => j:data) f
)
SELECT *
FROM flattened
ORDER BY date