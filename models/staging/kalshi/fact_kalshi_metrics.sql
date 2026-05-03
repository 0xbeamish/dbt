{{
    config(
        materialized="table",
        snowflake_warehouse="KALSHI",
    )
}}

WITH market_data_old AS (
  SELECT
    TO_DATE(f.value:date::string) AS date,
    f.value:ticker_name::string   AS ticker_name,
    f.value:open_interest::number AS open_interest,
    f.value:daily_volume::number  AS daily_volume
  FROM LANDING_DATABASE.PROD_LANDING.RAW_KALSHI_MARKET_DATA t,
       LATERAL FLATTEN(input => t.JSON_RAW) f
  WHERE f.value:ticker_name IS NOT NULL
),
market_data_new AS (
  SELECT
    TO_DATE(t.JSON_RAW:date::string) AS date,
    t.JSON_RAW:ticker_name::string   AS ticker_name,
    t.JSON_RAW:open_interest::number AS open_interest,
    t.JSON_RAW:daily_volume::number  AS daily_volume
  FROM LANDING_DATABASE.PROD_LANDING.RAW_KALSHI_MARKET_DATA t
  WHERE t.JSON_RAW:date::varchar IS NOT NULL
    AND t.JSON_RAW:ticker_name IS NOT NULL
),
market_data_union AS (
  SELECT * FROM market_data_old
  UNION ALL
  SELECT * FROM market_data_new
),
-- daily_volume is cumulative within a day, so MAX gives the EOD value;
-- OI is taken from the same snapshot to stay internally consistent.
market_data AS (
  SELECT date, ticker_name, daily_volume, open_interest
  FROM market_data_union
  QUALIFY ROW_NUMBER() OVER (
    PARTITION BY date, ticker_name
    ORDER BY daily_volume DESC NULLS LAST
  ) = 1
),
vol_and_oi AS (
  SELECT
    date,
    SUM(open_interest) AS open_interest,
    SUM(daily_volume)  AS spot_volume
  FROM market_data
  GROUP BY 1
),
trades_old AS (
  SELECT
    TO_DATE(f.value:date::string) AS date,
    COUNT(*) AS spot_txns
  FROM LANDING_DATABASE.PROD_LANDING.RAW_KALSHI_TRADE_DATA t,
       LATERAL FLATTEN(input => t.JSON_RAW) f
  WHERE t.JSON_RAW:date IS NULL
  GROUP BY 1
),
trades_new AS (
  SELECT
    TO_DATE(t.JSON_RAW:date::string) AS date,
    COUNT(*) AS spot_txns
  FROM LANDING_DATABASE.PROD_LANDING.RAW_KALSHI_TRADE_DATA t
  WHERE t.JSON_RAW:date::varchar IS NOT NULL
  GROUP BY 1
),
trades AS (
  SELECT
    date,
    SUM(spot_txns) AS spot_txns
  FROM (
    SELECT * FROM trades_old
    UNION ALL
    SELECT * FROM trades_new
  )
  GROUP BY 1
)
, active_markets as (
  SELECT 
    date,
    SUM(total_active_markets) AS active_markets
  FROM {{ ref("fact_kalshi_active_markets_by_category") }}
  group by date
)
SELECT
  v.date,
  v.open_interest,
  v.spot_volume,
  COALESCE(t.spot_txns, 0) AS spot_txns,
  am.active_markets AS active_markets
FROM vol_and_oi v
LEFT JOIN trades t USING (date)
LEFT JOIN active_markets am USING (date)
ORDER BY v.date

