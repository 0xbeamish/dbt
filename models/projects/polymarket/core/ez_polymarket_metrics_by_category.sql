{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET",
        database="POLYMARKET",
        schema="core",
        alias="ez_metrics_by_category",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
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
max_date_oi AS (
  SELECT MAX(extraction_date) AS extraction_date
  FROM {{ source('PROD_LANDING', 'raw_polymarket_oi_by_category') }}
),
arr_oi AS (
  SELECT
    f.value AS item
  FROM {{ source('PROD_LANDING', 'raw_polymarket_oi_by_category') }} t,
       LATERAL FLATTEN(input => TRY_PARSE_JSON(t.source_json)) f
  WHERE t.extraction_date = (SELECT extraction_date FROM max_date_oi)
),
defi_data AS (
  SELECT
    TO_DATE(arr.item:"date"::string)   AS date,
    arr.item:"category"::string        AS category,
    arr.item:"volume_notional"::float  AS spot_volume,
    oi.item:"open_interest"::float     AS open_interest
  FROM arr
  LEFT JOIN arr_oi oi ON TO_DATE(oi.item:"day"::string) = TO_DATE(arr.item:"date"::string)
    AND oi.item:"category"::string = arr.item:"category"::string
),
us_data AS (
  SELECT
    date,
    category,
    spot_volume,
    open_interest
  FROM {{ ref("fact_polymarket_us_metrics_by_category") }}
),
combined AS (
  SELECT date, category, spot_volume, open_interest FROM defi_data
  UNION ALL
  SELECT date, category, spot_volume, open_interest FROM us_data
),
agg AS (
  SELECT
    date,
    category,
    SUM(spot_volume) AS spot_volume,
    SUM(open_interest) AS open_interest
  FROM combined
  GROUP BY 1, 2
),
date_spine AS (
  {{ custom_date_spine(ctes_list=['agg'], column_name='category') }}
)

SELECT
  date_spine.date,
  date_spine.category,
  agg.spot_volume,
  agg.open_interest
FROM date_spine
LEFT JOIN agg USING (date, category)
