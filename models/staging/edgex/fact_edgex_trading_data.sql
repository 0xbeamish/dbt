{{
    config(
        materialized="table",
        snowflake_warehouse="MEDIUM",
    )
}}

WITH first_row AS (
  SELECT PARSE_JSON(SOURCE_JSON) AS j
  FROM {{ source("PROD_LANDING", "raw_edgex_klines") }}
  QUALIFY ROW_NUMBER() OVER (ORDER BY extraction_date ASC) = 1
),
klines AS (
  SELECT
      TO_DATE(TO_TIMESTAMP_LTZ(k.value:"klineTime"::number / 1000)) AS date,
      k.value:"contractName"::string AS contractName,
      k.value:"trades"::number AS trades,
      (k.value:"size"::float * k.value:"close"::float) AS volume,
      REGEXP_REPLACE(REPLACE(k.value:"contractName"::string, 'USD',''), '\\d+$', '') AS canonical_symbol
  FROM first_row,
       LATERAL FLATTEN(input => j:data) d,
       LATERAL FLATTEN(input => d.value:klineList) k
)
SELECT
    date,
    canonical_symbol AS symbol,
    SUM(trades) AS trades,
    SUM(volume) AS volume,
    LISTAGG(DISTINCT contractName, ',') WITHIN GROUP (ORDER BY contractName) AS merged_from
FROM klines
GROUP BY 1, 2
ORDER BY date DESC, symbol