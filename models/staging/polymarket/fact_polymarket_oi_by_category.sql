{{ config(materialized="table", snowflake_warehouse="POLYMARKET") }}

WITH max_date AS (
  SELECT MAX(extraction_date) AS extraction_date
  FROM {{ source('PROD_LANDING', 'raw_polymarket_oi_by_category') }}
),
arr AS (
  SELECT
    f.value AS item
  FROM {{ source('PROD_LANDING', 'raw_polymarket_oi_by_category') }} t,
       LATERAL FLATTEN(input => TRY_PARSE_JSON(t.source_json)) f
  WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
  TO_DATE(arr.item:"day"::string)          AS date,
  arr.item:"category"::string               AS category,
  arr.item:"open_interest"::float           AS open_interest
FROM arr