{{
    config(
        materialized="table",
        snowflake_warehouse="MEDIUM",
    )
}}

WITH raw AS (
    SELECT PARSE_JSON(SOURCE_JSON) AS j
    FROM {{ source("PROD_LANDING", "raw_edgex_fees") }}
    QUALIFY ROW_NUMBER() OVER (ORDER BY extraction_date ASC) = 1
),
flattened AS (
    SELECT 
        TO_DATE(TO_TIMESTAMP_LTZ(f.value:"dayTimestamp"::number / 1000)) AS date,
        f.value:"fee"::float AS fees
    FROM raw,
         LATERAL FLATTEN(input => j:data) f
)
SELECT *
FROM flattened
ORDER BY date