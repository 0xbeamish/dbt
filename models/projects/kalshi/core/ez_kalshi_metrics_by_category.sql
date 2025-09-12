{{
    config(
        materialized="table",
        snowflake_warehouse="KALSHI",
        database="KALSHI",
        schema="core",
        alias="ez_metrics_by_category",
        tags=["ez_metrics"]
    )
}}


WITH flat_trades AS (
  SELECT
    TO_DATE(f.value:date::string) AS date,
    f.value:report_ticker::STRING AS report_ticker
  FROM LANDING_DATABASE.PROD_LANDING.RAW_KALSHI_TRADE_DATA t,
       LATERAL FLATTEN(input => t.JSON_RAW) f
  WHERE f.value:report_ticker IS NOT NULL
),
daily_counts AS (
  SELECT
    date,
    report_ticker,
    COUNT(*) AS occurrences
  FROM flat_trades
  GROUP BY date, report_ticker
),
top10_daily AS (
  SELECT
    date,
    report_ticker,
    occurrences,
    ROW_NUMBER() OVER (PARTITION BY date ORDER BY occurrences DESC, report_ticker) AS rn
  FROM daily_counts
),
flat_markets AS (
  SELECT
    TO_DATE(f.value:date::string)  AS date,
    f.value:report_ticker::STRING  AS report_ticker,
    f.value:open_interest::NUMBER  AS open_interest,
    f.value:daily_volume::NUMBER   AS daily_volume
  FROM LANDING_DATABASE.PROD_LANDING.RAW_KALSHI_MARKET_DATA t,
       LATERAL FLATTEN(input => t.JSON_RAW) f
  WHERE f.value:report_ticker IS NOT NULL
),
market_daily AS (
  SELECT
    date,
    report_ticker,
    SUM(open_interest) AS total_open_interest,
    SUM(daily_volume)  AS total_volume
  FROM flat_markets
  GROUP BY date, report_ticker
)
SELECT
  d.date,
  d.report_ticker AS category,
  d.occurrences as spot_txns,
  m.total_open_interest as open_interest,
  m.total_volume as spot_volume
FROM top10_daily d
JOIN market_daily m
  ON m.date = d.date
 AND m.report_ticker = d.report_ticker
WHERE d.rn <= 10
ORDER BY d.date DESC, d.occurrences DESC, d.report_ticker