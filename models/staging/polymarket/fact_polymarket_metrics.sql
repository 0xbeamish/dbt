{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET"
    )
}}

WITH dau_raw AS (
  SELECT fill_timestamp::date AS date, LOWER(TO_VARCHAR(maker_address)) AS addr
  FROM {{ ref("fact_polymarket_order_filled") }}
  WHERE maker_address IS NOT NULL
  UNION ALL
  SELECT fill_timestamp::date AS date, LOWER(TO_VARCHAR(taker_address)) AS addr
  FROM {{ ref("fact_polymarket_order_filled") }}
  WHERE taker_address IS NOT NULL
),

dau AS (
  SELECT date, COUNT(DISTINCT addr) AS dau
  FROM dau_raw
  GROUP BY 1
),

per_order AS (
  SELECT
      ORDER_ID,
      DATE_TRUNC('day', FILL_TIMESTAMP) AS date,
      TAKER_ADDRESS AS taker_address,
      SIDE,
      MAKER_AMOUNT_FILLED,
      TAKER_AMOUNT_FILLED
  FROM (
      SELECT
          *,
          ROW_NUMBER() OVER (PARTITION BY ORDER_ID ORDER BY FILL_TIMESTAMP) AS rn
      FROM {{ ref("fact_polymarket_order_filled") }}
  )
  WHERE rn = 1
),

volume AS (
  SELECT
      date,
      SUM(
        CASE
          WHEN taker_address IN (
            '0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e',
            '0xc5d563a36ae78145c45a50134d48a1215220f80a',
            '0xe111180000d2663c0091e4f400237545b87b996b',
            '0xe2222d279d744050d28e00520010520000310f59'
          ) THEN
            CASE
              WHEN side = 'BUY' THEN TAKER_AMOUNT_FILLED / 1e6
              ELSE                  MAKER_AMOUNT_FILLED / 1e6
            END
          ELSE NULL
        END
      ) AS volume_notional,
      SUM(
        CASE
          WHEN side = 'BUY' THEN MAKER_AMOUNT_FILLED / 1e6
          ELSE                  TAKER_AMOUNT_FILLED / 1e6
        END
      ) AS volume_usdc,
      COUNT(*) AS unique_orders
  FROM per_order
  GROUP BY 1
),


trades AS (
  SELECT
    DATE_TRUNC('day', fill_timestamp) AS date,
    COUNT(DISTINCT transaction_hash) AS txns
  FROM {{ ref("fact_polymarket_order_filled") }}
  GROUP BY 1
),

oi AS (
  SELECT
    date,
    SUM(open_interest) AS open_interest
  FROM {{ ref("fact_polymarket_oi_by_category") }}
  GROUP BY 1
)

SELECT
  t.date,
  d.dau,
  v.volume_notional as volume,
  t.txns,
  o.open_interest
FROM trades t
LEFT JOIN dau d USING (date)
LEFT JOIN volume v USING (date)
LEFT JOIN oi o USING (date)
