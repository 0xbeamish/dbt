{{
    config(
        materialized="table",
        snowflake_warehouse="KALSHI",
    )
}}

WITH vol_and_oi_old AS (
  SELECT
    TO_DATE(f.value:date::string) AS date,
    SUM(f.value:open_interest::number) AS open_interest,
    SUM(f.value:daily_volume::number)  AS spot_volume
  FROM LANDING_DATABASE.PROD_LANDING.RAW_KALSHI_MARKET_DATA t,
       LATERAL FLATTEN(input => t.JSON_RAW) f
  GROUP BY 1
),
vol_and_oi_new AS (
  SELECT
    TO_DATE(t.JSON_RAW:date::string) AS date,
    SUM(t.JSON_RAW:open_interest::number) AS open_interest,
    SUM(t.JSON_RAW:daily_volume::number)  AS spot_volume
  FROM LANDING_DATABASE.PROD_LANDING.RAW_KALSHI_MARKET_DATA t
  WHERE t.JSON_RAW:date::varchar IS NOT NULL
  GROUP BY 1
),
vol_and_oi AS (
  SELECT
    date,
    SUM(open_interest) AS open_interest,
    SUM(spot_volume)   AS spot_volume
  FROM (
    SELECT * FROM vol_and_oi_old
    UNION ALL
    SELECT * FROM vol_and_oi_new
  )
  GROUP BY 1
),
trades_old AS (
  SELECT
    TO_DATE(f.value:date::string) AS date,
    COUNT(*) AS spot_txns,
    SUM(f.value:contracts_traded::number * f.value:price::number) AS trade_notional_volume
  FROM LANDING_DATABASE.PROD_LANDING.RAW_KALSHI_TRADE_DATA t,
       LATERAL FLATTEN(input => t.JSON_RAW) f
  WHERE t.JSON_RAW:date IS NULL
  GROUP BY 1
),
trades_new AS (
  SELECT
    TO_DATE(t.JSON_RAW:date::string) AS date,
    COUNT(*) AS spot_txns,
    SUM(t.JSON_RAW:contracts_traded::number * t.JSON_RAW:price::number) AS trade_notional_volume
  FROM LANDING_DATABASE.PROD_LANDING.RAW_KALSHI_TRADE_DATA t
  WHERE t.JSON_RAW:date::varchar IS NOT NULL
  GROUP BY 1
),
trades AS (
  SELECT
    date,
    SUM(spot_txns)             AS spot_txns,
    SUM(trade_notional_volume) AS trade_notional_volume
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
  COALESCE(t.spot_txns, 0)            AS spot_txns,
  COALESCE(t.trade_notional_volume,0) AS trade_notional_volume,
  am.active_markets AS active_markets
FROM vol_and_oi v
LEFT JOIN trades t USING (date)
LEFT JOIN active_markets am USING (date)
ORDER BY v.date

