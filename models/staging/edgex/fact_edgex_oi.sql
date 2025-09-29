{{
    config(
        materialized="table",
        snowflake_warehouse="EDGEX",
    )
}}

WITH base AS (
  SELECT 
    PARSE_JSON(SOURCE_JSON) AS j,
    EXTRACTION_DATE
  FROM {{ source("PROD_LANDING", "raw_edgex_tickers") }}
),
latest_per_day AS (
  SELECT
    j,
    EXTRACTION_DATE::DATE AS date,
    EXTRACTION_DATE       AS ts
  FROM base
  QUALIFY ROW_NUMBER() OVER (
    PARTITION BY EXTRACTION_DATE::DATE
    ORDER BY EXTRACTION_DATE DESC
  ) = 1
),
tickers AS (
  SELECT
    l.date,
    t.value:"contractName"::string AS contractName,
    t.value:"oraclePrice"::float as price,
    t.value:"openInterest"::float  AS open_interest
  FROM latest_per_day l,
       LATERAL FLATTEN(input => j) t
),
normalized AS (
  SELECT
    date,
    REGEXP_REPLACE(REPLACE(contractName, 'USD',''), '\\d+$', '') AS symbol,
    contractName,
    price,
    open_interest
  FROM tickers
)
SELECT
  date,
  symbol,
  SUM(price * open_interest) AS open_interest,
  LISTAGG(DISTINCT contractName, ',') WITHIN GROUP (ORDER BY contractName) AS merged_from
FROM normalized
GROUP BY 1, 2
ORDER BY date DESC, symbol

