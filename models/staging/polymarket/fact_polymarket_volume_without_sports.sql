{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET",
    )
}}

WITH max_date AS (
  SELECT MAX(extraction_date) AS extraction_date
  FROM {{ source('PROD_LANDING', 'raw_polymarket_volume') }}
),
arr AS (
  SELECT
    f.value AS item
  FROM {{ source('PROD_LANDING', 'raw_polymarket_volume') }} t,
       LATERAL FLATTEN(input => TRY_PARSE_JSON(t.source_json)) f
  WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
), 
combined AS (
    SELECT
    TO_DATE(item:"date"::string)          AS date,
    item:"category"::string               AS category,
    item:"volume_notional"::float         AS spot_volume
    FROM arr
    where item:"category"::string != 'Sports'
)
SELECT 
    date,
    sum(spot_volume) as spot_volume
FROM combined
GROUP BY 1