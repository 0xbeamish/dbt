{{
    config(
        materialized="table",
        snowflake_warehouse="UNISWAP_SM",
    )
}}



WITH latest AS (
  SELECT
    extraction_date,
    source_json
  FROM {{ source("PROD_LANDING", "raw_uniswap_v4_tvl") }}
  QUALIFY ROW_NUMBER() OVER (ORDER BY extraction_date DESC) = 1
),
flattened AS (
SELECT 
   TRY_TO_DATE(SPLIT_PART(f.value:"date"::string, ' ', 1)) as date,
    f.value:"chain"::string as chain,
    f.value:"total_tvl_usd"::FLOAT as tvl,
FROM latest l,
       LATERAL FLATTEN(input => PARSE_JSON(l.source_json)) f
)
SELECT * FROM flattened