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

WITH defi_data AS (
  SELECT
    date,
    category,
    spot_volume,
    open_interest
  FROM {{ ref("fact_polymarket_metrics_by_category") }}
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
