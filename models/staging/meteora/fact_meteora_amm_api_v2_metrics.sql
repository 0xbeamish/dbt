{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
    )
}}


WITH parsed_data AS (
  SELECT
    DATE(EXTRACTION_DATE) as date,
    EXTRACTION_DATE,
    PARSE_JSON(SOURCE_JSON) as json_data
  FROM {{ source('PROD_LANDING', 'raw_meteora_amm_metrics_v2') }}
)
SELECT 
    date,
    json_data:daily_fees::FLOAT as fees,
    json_data:daily_volume::FLOAT as volume,
    json_data:total_count::FLOAT as total_pools
FROM parsed_data




