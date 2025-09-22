{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET",
        database="POLYMARKET",
        schema="core",
        alias="ez_metrics_by_category",
        tags=["ez_metrics"]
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
)
SELECT
  TO_DATE(item:"date"::string)          AS date,
  item:"category"::string               AS category,
  item:"volume_notional"::float         AS spot_volume
FROM arr