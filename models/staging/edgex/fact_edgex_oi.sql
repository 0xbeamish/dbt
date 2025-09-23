{{
    config(
        materialized="table",
        snowflake_warehouse="MEDIUM",
    )
}}

WITH latest AS (
  SELECT 
    PARSE_JSON(SOURCE_JSON) AS j,
    EXTRACTION_DATE
  FROM {{ source("PROD_LANDING", "raw_edgex_tickers") }}
  QUALIFY ROW_NUMBER() OVER (ORDER BY extraction_date DESC) = 1
),
tickers AS (
  SELECT
    l.EXTRACTION_DATE AS date,
    t.value:"contractName"::string AS contractName,
    t.value:"openInterest"::float  AS open_interest
  FROM latest l,
       LATERAL FLATTEN(input => j) t
),
normalized AS (
  SELECT
    date,
    REGEXP_REPLACE(REPLACE(contractName, 'USD',''), '\\d+$', '') AS symbol,
    contractName,
    open_interest
  FROM tickers
)
SELECT
  date,
  symbol,
  SUM(open_interest) AS open_interest,
  LISTAGG(DISTINCT contractName, ',') WITHIN GROUP (ORDER BY contractName) AS merged_from
FROM normalized
GROUP BY 1, 2
ORDER BY date DESC, symbol

