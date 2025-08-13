{{ config(snowflake_warehouse="DEBRIDGE", materialized="table") }}


WITH src AS (
  SELECT
      EXTRACTION_DATE,
      PARSE_JSON(SOURCE_JSON) AS j
  FROM {{ source("PROD_LANDING", "raw_debridge_buybacks") }}
),
points AS (
  SELECT
      TO_DATE(e.value:date::string)        AS buyback_date,
      e.value:amount::float                AS amount_native,
      s.EXTRACTION_DATE
  FROM src s,
       LATERAL FLATTEN(input => s.j) e
),
latest_per_day AS (
  SELECT
      buyback_date,
      amount_native,
      EXTRACTION_DATE,
      ROW_NUMBER() OVER (PARTITION BY buyback_date ORDER BY EXTRACTION_DATE DESC) AS rn
  FROM points
)
SELECT
    buyback_date as date,
    amount_native AS daily_buyback_native,
    SUM(amount_native) OVER (
        ORDER BY date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    )                                            AS cumulative_buyback_native
FROM latest_per_day
WHERE rn = 1
ORDER BY date