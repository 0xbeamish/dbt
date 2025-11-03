{{
    config(
        materialized="table",
        snowflake_warehouse="LIGHTER",
    )
}}


WITH
snaps AS (
  SELECT
      MARKET_ID,
      TRY_PARSE_JSON(ASKS) AS asks_json,
      TRY_PARSE_JSON(BIDS) AS bids_json,
      TRY_TO_TIMESTAMP_NTZ(EXTRACTION_TIMESTAMP) AS ts,
      TO_DATE(TRY_TO_TIMESTAMP_NTZ(EXTRACTION_TIMESTAMP)) AS day
  FROM LANDING_DATABASE.prod_landing.RAW_LIGHTER_DEPTH_SNAPSHOTS
  WHERE ASKS IS NOT NULL AND BIDS IS NOT NULL
  AND day > '2025-10-22'
),

asks_flat AS (
  SELECT
    s.market_id,
    s.day,
    s.ts,
    TRY_TO_NUMBER(lf.value:price::string) AS price,
    TRY_TO_NUMBER(lf.value:remaining_base_amount::string) AS size
  FROM snaps s,
       LATERAL FLATTEN(input => s.asks_json) lf
  WHERE TRY_TO_NUMBER(lf.value:price::string) IS NOT NULL
    AND TRY_TO_NUMBER(lf.value:remaining_base_amount::string) IS NOT NULL
),

bids_flat AS (
  SELECT
    s.market_id,
    s.day,
    s.ts,
    TRY_TO_NUMBER(lf.value:price::string) AS price,
    TRY_TO_NUMBER(lf.value:remaining_base_amount::string) AS size
  FROM snaps s,
       LATERAL FLATTEN(input => s.bids_json) lf
  WHERE TRY_TO_NUMBER(lf.value:price::string) IS NOT NULL
    AND TRY_TO_NUMBER(lf.value:remaining_base_amount::string) IS NOT NULL
),

best_ask AS (
  SELECT market_id, day, ts, MIN(price) AS best_ask
  FROM asks_flat
  GROUP BY market_id, day, ts
),

best_bid AS (
  SELECT market_id, day, ts, MAX(price) AS best_bid
  FROM bids_flat
  GROUP BY market_id, day, ts
),

tob AS (
  SELECT 
      a.market_id,
      a.day,
      a.ts,
      a.best_ask,
      b.best_bid,
      (a.best_ask + b.best_bid)/2 AS mid
  FROM best_ask a
  JOIN best_bid b
    ON a.market_id = b.market_id AND a.ts = b.ts
),

depth_calc AS (
  SELECT 
      t.market_id,
      t.day,
      t.ts,
      v.bp,
      t.mid * (1 + v.bp/10000.0) AS upper_price,
      t.mid * (1 - v.bp/10000.0) AS lower_price
  FROM tob t,
       LATERAL (SELECT COLUMN1::FLOAT AS bp FROM VALUES (1.0), (2), (3.0)) v
),

ask_depth AS (
  SELECT 
      a.market_id,
      a.day,
      a.ts,
      d.bp,
      SUM(a.size) AS ask_depth
  FROM asks_flat a
  JOIN depth_calc d
    ON a.market_id = d.market_id AND a.ts = d.ts
  WHERE a.price BETWEEN d.lower_price AND d.upper_price
  GROUP BY 1,2,3,4
),

bid_depth AS (
  SELECT 
      b.market_id,
      b.day,
      b.ts,
      d.bp,
      SUM(b.size) AS bid_depth
  FROM bids_flat b
  JOIN depth_calc d
    ON b.market_id = d.market_id AND b.ts = d.ts
  WHERE b.price BETWEEN d.lower_price AND d.upper_price
  GROUP BY 1,2,3,4
),

combined AS (
  SELECT 
      a.market_id,
      a.day,
      a.ts,
      a.bp,
      a.ask_depth,
      b.bid_depth,
      a.ask_depth + b.bid_depth AS depth,
      (a.ask_depth + b.bid_depth) / 2 AS depth_per_side
  FROM ask_depth a
  JOIN bid_depth b
    ON a.market_id = b.market_id AND a.ts = b.ts AND a.bp = b.bp
)
SELECT 
    market_id,
    day,
    bp,
    AVG(ask_depth) AS avg_ask_depth,
    AVG(bid_depth) AS avg_bid_depth,
    AVG(depth) AS depth,
    AVG(depth_per_side) AS depth_per_side
FROM combined
WHERE market_id = 1  -- BTC
GROUP BY 1,2,3