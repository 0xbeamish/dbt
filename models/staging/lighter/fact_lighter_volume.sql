{{
    config(
        materialized="table",
        snowflake_warehouse="LIGHTER"
    )
}}

WITH latest AS (
  SELECT SOURCE_JSON, extraction_date
  FROM {{ source("PROD_LANDING", "raw_lighter_daily_candlestick_data") }}
  where extraction_date = (select max(extraction_date) from {{ source("PROD_LANDING", "raw_lighter_daily_candlestick_data") }} )
)
SELECT
  TO_DATE(TO_TIMESTAMP_NTZ(f.value:"timestamp"::NUMBER / 1000)) AS date,
  f.value:"symbol"::STRING AS symbol,
  f.value:"volume1"::FLOAT AS perp_volume
FROM latest,
LATERAL FLATTEN(input => PARSE_JSON(SOURCE_JSON)) AS f
ORDER BY date, symbol