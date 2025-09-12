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
  FROM {{ source("PROD_LANDING", "raw_kalshi_trade_data") }} t,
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
flat_markets AS (
  SELECT
    TO_DATE(f.value:date::string)  AS date,
    f.value:report_ticker::STRING  AS report_ticker,
    f.value:open_interest::NUMBER  AS open_interest,
    f.value:daily_volume::NUMBER   AS daily_volume
  FROM {{ source("PROD_LANDING", "raw_kalshi_market_data") }} t,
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
),
classified AS (
  SELECT
    d.date,
    CASE
      WHEN LOWER(d.report_ticker) ILIKE '%politic%'
        OR LOWER(d.report_ticker) ILIKE '%elect%'
        OR LOWER(d.report_ticker) ILIKE '%election%'
        OR LOWER(d.report_ticker) ILIKE '%gov%'
        OR LOWER(d.report_ticker) ILIKE '%government%'
        OR LOWER(d.report_ticker) ILIKE '%senate%'
        OR LOWER(d.report_ticker) ILIKE '%president%'
        OR LOWER(d.report_ticker) ILIKE '%congress%'
        OR LOWER(d.report_ticker) ILIKE '%vote%'
        OR LOWER(d.report_ticker) ILIKE '%poll%'
        OR LOWER(d.report_ticker) ILIKE '%house%'
        OR LOWER(d.report_ticker) ILIKE '%primary%'
        OR LOWER(d.report_ticker) ILIKE '%dem%'
        OR LOWER(d.report_ticker) ILIKE '%gop%'
        OR LOWER(d.report_ticker) ILIKE '%republican%'
        OR LOWER(d.report_ticker) ILIKE '%democrat%'
        OR LOWER(d.report_ticker) ILIKE '%biden%'
        OR LOWER(d.report_ticker) ILIKE '%trump%'
        OR LOWER(d.report_ticker) ILIKE '%kamala%'
        THEN 'politics'
      WHEN LOWER(d.report_ticker) ILIKE '%crypto%'
        OR LOWER(d.report_ticker) ILIKE '%btc%'
        OR LOWER(d.report_ticker) ILIKE '%bitcoin%'
        OR LOWER(d.report_ticker) ILIKE '%eth%'
        OR LOWER(d.report_ticker) ILIKE '%ether%'
        OR LOWER(d.report_ticker) ILIKE '%sol%'
        OR LOWER(d.report_ticker) ILIKE '%solana%'
        OR LOWER(d.report_ticker) ILIKE '%defi%'
        OR LOWER(d.report_ticker) ILIKE '%nft%'
        OR LOWER(d.report_ticker) ILIKE '%web3%'
        OR LOWER(d.report_ticker) ILIKE '%blockchain%'
        OR LOWER(d.report_ticker) ILIKE '%doge%'
        OR LOWER(d.report_ticker) ILIKE '%dogecoin%'
        OR LOWER(d.report_ticker) ILIKE '%pepe%'
        OR LOWER(d.report_ticker) ILIKE '%memecoin%'
        OR LOWER(d.report_ticker) ILIKE '%token%'
        THEN 'crypto'
      WHEN LOWER(d.report_ticker) ILIKE '%sport%'
        OR LOWER(d.report_ticker) ILIKE '%football%'
        OR LOWER(d.report_ticker) ILIKE '%soccer%'
        OR LOWER(d.report_ticker) ILIKE '%basketball%'
        OR LOWER(d.report_ticker) ILIKE '%baseball%'
        OR LOWER(d.report_ticker) ILIKE '%tennis%'
        OR LOWER(d.report_ticker) ILIKE '%golf%'
        OR LOWER(d.report_ticker) ILIKE '%nfl%'
        OR LOWER(d.report_ticker) ILIKE '%nba%'
        OR LOWER(d.report_ticker) ILIKE '%mlb%'
        OR LOWER(d.report_ticker) ILIKE '%nhl%'
        OR LOWER(d.report_ticker) ILIKE '%fifa%'
        OR LOWER(d.report_ticker) ILIKE '%epl%'
        OR LOWER(d.report_ticker) ILIKE '%wta%'
        OR LOWER(d.report_ticker) ILIKE '%atp%'
        OR LOWER(d.report_ticker) ILIKE '%ncaaf%'
        OR LOWER(d.report_ticker) ILIKE '%ncaab%'
        OR LOWER(d.report_ticker) ILIKE '%college%'
        OR LOWER(d.report_ticker) ILIKE '%champ%'
        OR LOWER(d.report_ticker) ILIKE '%match%'
        OR LOWER(d.report_ticker) ILIKE '%game%'
        OR LOWER(d.report_ticker) ILIKE '%league%'
        OR LOWER(d.report_ticker) ILIKE '%tournament%'
        THEN 'sports'
      ELSE 'other'
    END AS tag,
    d.occurrences,
    m.total_open_interest,
    m.total_volume
  FROM daily_counts d
  LEFT JOIN market_daily m
    ON m.date = d.date
   AND m.report_ticker = d.report_ticker
)
SELECT
  date,
  tag as category,
  SUM(occurrences) AS spot_txns,
  SUM(total_open_interest) AS open_interest,
  SUM(total_volume) AS spot_volume
FROM classified
GROUP BY date, category
ORDER BY date DESC, 
         CASE category 
           WHEN 'politics' THEN 1
           WHEN 'crypto' THEN 2
           WHEN 'sports' THEN 3
           ELSE 4
         END