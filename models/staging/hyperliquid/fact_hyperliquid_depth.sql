{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
    )
}}


WITH
snaps AS (
  SELECT
      PAIR AS contractname,
      TRY_PARSE_JSON(ASKS) AS asks_json,
      TRY_PARSE_JSON(BIDS) AS bids_json,
      TRY_TO_TIMESTAMP_NTZ(EXTRACTION_TIMESTAMP) AS ts,
      TO_DATE(TRY_TO_TIMESTAMP_NTZ(EXTRACTION_TIMESTAMP)) AS day
  FROM LANDING_DATABASE.prod_landing.RAW_HYPERLIQUID_PERP_DEPTH_SNAPSHOTS
  WHERE ASKS IS NOT NULL AND BIDS IS NOT NULL
),

asks_flat AS (
  SELECT
    s.contractname,
    s.day,
    s.ts,
    TRY_TO_NUMBER(lf.value[0]::string) AS price,
    TRY_TO_NUMBER(lf.value[1]::string) AS size
  FROM snaps s,
       LATERAL FLATTEN(input => s.asks_json) lf
  WHERE TRY_TO_NUMBER(lf.value[0]::string) IS NOT NULL
    AND TRY_TO_NUMBER(lf.value[1]::string) IS NOT NULL
),

bids_flat AS (
  SELECT
    s.contractname,
    s.day,
    s.ts,
    TRY_TO_NUMBER(lf.value[0]::string) AS price,
    TRY_TO_NUMBER(lf.value[1]::string) AS size
  FROM snaps s,
       LATERAL FLATTEN(input => s.bids_json) lf
  WHERE TRY_TO_NUMBER(lf.value[0]::string) IS NOT NULL
    AND TRY_TO_NUMBER(lf.value[1]::string) IS NOT NULL
),

best_ask AS (
  SELECT contractname, day, ts, MIN(price) AS best_ask
  FROM asks_flat
  GROUP BY contractname, day, ts
),

best_bid AS (
  SELECT contractname, day, ts, MAX(price) AS best_bid
  FROM bids_flat
  GROUP BY contractname, day, ts
),

tob AS (
  SELECT 
      a.contractname,
      a.day,
      a.ts,
      a.best_ask,
      b.best_bid,
      (a.best_ask + b.best_bid)/2 AS mid
  FROM best_ask a
  JOIN best_bid b
    ON a.contractname = b.contractname AND a.ts = b.ts
),

-- define different bp buckets
depth_calc AS (
  SELECT 
      tob.contractname,
      tob.day,
      tob.ts,
      v.bp,
      tob.mid * (1 + v.bp/10000.0) AS upper_price,
      tob.mid * (1 - v.bp/10000.0) AS lower_price
  FROM tob,
       LATERAL (SELECT COLUMN1::FLOAT AS bp FROM VALUES (1.0), (2), (3.0)) v
),

ask_depth AS (
  SELECT 
      a.contractname,
      a.day,
      a.ts,
      d.bp,
      SUM(a.size) AS ask_depth
  FROM asks_flat a
  JOIN depth_calc d
    ON a.contractname = d.contractname AND a.ts = d.ts
  WHERE a.price BETWEEN d.lower_price AND d.upper_price
  GROUP BY 1,2,3,4
),

bid_depth AS (
  SELECT 
      b.contractname,
      b.day,
      b.ts,
      d.bp,
      SUM(b.size) AS bid_depth
  FROM bids_flat b
  JOIN depth_calc d
    ON b.contractname = d.contractname AND b.ts = d.ts
  WHERE b.price BETWEEN d.lower_price AND d.upper_price
  GROUP BY 1,2,3,4
),

combined AS (
  SELECT 
      a.contractname,
      a.day,
      a.ts,
      a.bp,
      a.ask_depth,
      b.bid_depth,
      a.ask_depth + b.bid_depth AS depth,
      (a.ask_depth + b.bid_depth) / 2 AS depth_per_side
  FROM ask_depth a
  JOIN bid_depth b
    ON a.contractname = b.contractname AND a.ts = b.ts AND a.bp = b.bp
)

SELECT 
      contractname,
      day,
      bp,
      AVG(ask_depth) AS avg_ask_depth,
      AVG(bid_depth) AS avg_bid_depth,
      AVG(depth)     AS depth,
      AVG(depth_per_side) AS depth_per_side
  FROM combined
  WHERE contractname ILIKE '%BTC%'
  GROUP BY 1,2,3
