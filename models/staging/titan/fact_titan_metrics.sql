{{
    config(
        materialized="table",
        snowflake_warehouse="TITAN",
    )
}}

WITH latest AS (
  SELECT
    extraction_date,
    source_json
  FROM {{ source("PROD_LANDING", "raw_titan_volume") }}
  QUALIFY ROW_NUMBER() OVER (ORDER BY extraction_date DESC) = 1
),
flattened AS (
SELECT 
    TO_DATE(f.value:"date"::string) AS date,
    f.value:"project"::string as category,
    f.value:"symbol"::string as token,
    f.value:"dau"::INT as dau,
    f.value:"txns"::INT as txns,
    f.value:"volume_usd"::FLOAT as volume,
FROM latest l,
       LATERAL FLATTEN(input => PARSE_JSON(l.source_json)) f
)
SELECT 
    date,
    category,
    token,
    dau,
    txns,
    volume
 FROM flattened