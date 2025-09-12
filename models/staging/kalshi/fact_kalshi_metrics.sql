{{
    config(
        materialized="table",
        snowflake_warehouse="KALSHI",
    )
}}


WITH vol_and_oi AS (
  SELECT
    TO_DATE(f.value:date::string) AS date,
    SUM(f.value:open_interest::number) AS open_interest,
    SUM(f.value:daily_volume::number) AS spot_volume
  FROM {{ source("PROD_LANDING", "raw_kalshi_market_data") }} t,
       LATERAL FLATTEN(input => t.JSON_RAW) f
  GROUP BY 1
),
trades AS (
  SELECT
    TO_DATE(f.value:date::string) AS date,
    COUNT(*) AS spot_txns,
    SUM(f.value:contracts_traded::number
        * f.value:price::number)  AS trade_notional_volume
  FROM {{ source("PROD_LANDING", "raw_kalshi_trade_data") }} t,
       LATERAL FLATTEN(input => t.JSON_RAW) f
  GROUP BY 1
)
SELECT
  v.date,
  v.open_interest,
  v.spot_volume,
  COALESCE(t.spot_txns, 0) AS spot_txns,
  COALESCE(t.trade_notional_volume, 0)  AS trade_notional_volume
FROM vol_and_oi v
LEFT JOIN trades t USING (date)
ORDER BY v.date
