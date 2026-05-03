{{
    config(
        materialized="table",
        snowflake_warehouse="KALSHI",
    )
}}


WITH cat AS (
  SELECT DISTINCT
         SERIES_TICKER AS report_ticker,
         CATEGORY AS category
  FROM {{ source("DLT_LANDING", "kalshi_market_metadata") }}
  WHERE SERIES_TICKER IS NOT NULL
  QUALIFY ROW_NUMBER() OVER (PARTITION BY SERIES_TICKER ORDER BY _dlt_load_id DESC) = 1
),
seed_overrides AS (
    SELECT ticker_prefix, category AS override_category
    FROM {{ ref('kalshi_series_ticker_category_overrides') }}
),
market_data_old AS (
  SELECT
    TO_DATE(f.value:date::string)  AS date,
    f.value:report_ticker::string  AS report_ticker,
    f.value:ticker_name::string    AS ticker_name,
    f.value:open_interest::number  AS open_interest,
    f.value:daily_volume::number   AS daily_volume
  FROM {{ source("PROD_LANDING", "raw_kalshi_market_data") }} t,
       LATERAL FLATTEN(input => t.JSON_RAW) f
  WHERE f.value:report_ticker IS NOT NULL
    AND f.value:ticker_name IS NOT NULL
),
market_data_new AS (
    SELECT
        TO_DATE(t.JSON_RAW:date::STRING)   AS date,
        t.JSON_RAW:report_ticker::STRING   AS report_ticker,
        t.JSON_RAW:ticker_name::STRING     AS ticker_name,
        t.JSON_RAW:open_interest::NUMBER   AS open_interest,
        t.JSON_RAW:daily_volume::NUMBER    AS daily_volume
    FROM {{ source("PROD_LANDING", "raw_kalshi_market_data") }} t
    WHERE t.JSON_RAW:date::VARCHAR IS NOT NULL
    AND t.JSON_RAW:report_ticker IS NOT NULL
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
    SELECT date, report_ticker, open_interest, daily_volume
    FROM market_data_union
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY date, ticker_name
        ORDER BY daily_volume DESC NULLS LAST
    ) = 1
),
market_data_agg AS (
  SELECT
    date,
    report_ticker,
    SUM(daily_volume) AS daily_volume,
    SUM(open_interest) AS open_interest
  FROM market_data
  GROUP BY 1, 2
),
trades_old AS (
  SELECT
    TO_DATE(f.value:date::string)         AS date,
    f.value:report_ticker::string         AS report_ticker,
    SUM(f.value:contracts_traded::number) AS contracts_traded,
    COUNT(*)                              AS spot_txns
  FROM {{ source("PROD_LANDING", "raw_kalshi_trade_data") }} t,
       LATERAL FLATTEN(input => t.JSON_RAW) f
  WHERE f.value:report_ticker IS NOT NULL
  GROUP BY 1, 2
),
trades_new AS (
  SELECT
    TO_DATE(t.JSON_RAW:date::STRING)         AS date,
    t.JSON_RAW:report_ticker::STRING         AS report_ticker,
    SUM(t.JSON_RAW:contracts_traded::NUMBER) AS contracts_traded,
    COUNT(*)                                AS spot_txns
  FROM {{ source("PROD_LANDING", "raw_kalshi_trade_data") }} t
  WHERE t.JSON_RAW:date::VARCHAR IS NOT NULL
  AND t.JSON_RAW:report_ticker IS NOT NULL
  GROUP BY 1, 2
),
trades AS (
  SELECT * FROM trades_old
  UNION ALL
  SELECT * FROM trades_new
),
combined AS (
  SELECT
    COALESCE(m.date, t.date)                 AS date,
    COALESCE(m.report_ticker, t.report_ticker) AS report_ticker,
    COALESCE(m.daily_volume, 0)              AS volume,
    COALESCE(m.open_interest, 0)             AS open_interest,
    COALESCE(t.contracts_traded, 0)          AS contracts_traded,
    COALESCE(t.spot_txns, 0)                 AS spot_txns
  FROM market_data_agg m
  FULL OUTER JOIN trades t
    ON m.report_ticker = t.report_ticker
   AND m.date = t.date
),
seed_resolved AS (
    SELECT
        cb.report_ticker,
        s.override_category
    FROM (SELECT DISTINCT report_ticker FROM combined) cb
    INNER JOIN seed_overrides s ON cb.report_ticker LIKE s.ticker_prefix || '%'
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY cb.report_ticker
        ORDER BY LENGTH(s.ticker_prefix) DESC
    ) = 1
),
combined_without_sports AS (
    SELECT
    cb.date AS date,
    COALESCE(NULLIF(TRIM(c.CATEGORY), ''), sr.override_category, 'Other') AS category,
    SUM(cb.volume)                       AS spot_volume,
    SUM(cb.open_interest)                AS open_interest,
    SUM(cb.contracts_traded)             AS contracts_traded,
    SUM(cb.spot_txns)                    AS spot_txns
    FROM combined cb
    LEFT JOIN cat c
    ON cb.report_ticker = c.report_ticker
    LEFT JOIN seed_resolved sr
    ON cb.report_ticker = sr.report_ticker
    WHERE COALESCE(NULLIF(TRIM(c.CATEGORY), ''), sr.override_category, 'Other') != 'Sports'
    GROUP BY 1, 2
    ORDER BY 1, 2
)
SELECT
    date,
    sum(spot_volume) as spot_volume,
    sum(open_interest) as open_interest,
    sum(contracts_traded) as contracts_traded,
    sum(spot_txns) as spot_txns
 FROM combined_without_sports
 group by 1
