{{
    config(
        materialized="table",
        snowflake_warehouse="LIGHTER"
    )
}}

WITH latest_candlestick AS (
  SELECT SOURCE_JSON, extraction_date
  FROM {{ source("PROD_LANDING", "raw_lighter_daily_candlestick_data") }}
  WHERE extraction_date = (SELECT MAX(extraction_date) FROM {{ source("PROD_LANDING", "raw_lighter_daily_candlestick_data") }})
),

latest_candles AS (
  SELECT SOURCE_JSON, extraction_date
  FROM {{ source("PROD_LANDING", "raw_lighter_daily_candles") }}
  WHERE extraction_date = (SELECT MAX(extraction_date) FROM {{ source("PROD_LANDING", "raw_lighter_daily_candles") }})
),

candlestick_parsed AS (
  SELECT
    TO_DATE(TO_TIMESTAMP_NTZ(f.value:"timestamp"::NUMBER / 1000)) AS date,
    f.value:"symbol"::STRING AS symbol,
    f.value:"volume1"::FLOAT AS perp_volume,
    NULL::FLOAT AS open_price,
    NULL::FLOAT AS high_price,
    NULL::FLOAT AS low_price,
    NULL::FLOAT AS close_price,
    NULL::INT AS market_id,
    'candlestick_data' AS source_table
  FROM latest_candlestick,
  LATERAL FLATTEN(input => PARSE_JSON(SOURCE_JSON)) AS f
),

candles_parsed AS (
  SELECT
    TO_DATE(TO_TIMESTAMP_NTZ(f.value:"t"::NUMBER / 1000)) AS date,
    f.value:"symbol"::STRING AS symbol,
    f.value:"V"::FLOAT AS perp_volume,
    f.value:"o"::FLOAT AS open_price,
    f.value:"h"::FLOAT AS high_price,
    f.value:"l"::FLOAT AS low_price,
    f.value:"c"::FLOAT AS close_price,
    f.value:"market_id"::INT AS market_id,
    'candles' AS source_table
  FROM latest_candles,
  LATERAL FLATTEN(input => PARSE_JSON(SOURCE_JSON)) AS f
)

SELECT 
  date,
  symbol,
  perp_volume
FROM candlestick_parsed
UNION ALL
SELECT 
  date,
  symbol,
  perp_volume
FROM candles_parsed
ORDER BY date, symbol