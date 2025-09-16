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
      LOWER(TO_VARCHAR(TAKER_ADDRESS))     AS taker_address,
      LOWER(TO_VARCHAR(MAKER_ASSET_ID))    AS maker_asset_id,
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
            '0xc5d563a36ae78145c45a50134d48a1215220f80a'
          ) THEN
            CASE
              WHEN maker_asset_id IN ('0','0x0') THEN TAKER_AMOUNT_FILLED / 1e6
              ELSE                                   MAKER_AMOUNT_FILLED / 1e6
            END
          ELSE NULL
        END
      ) AS volume_notional,
      SUM(
        CASE
          WHEN maker_asset_id IN ('0','0x0')
            THEN MAKER_AMOUNT_FILLED / 1e6
          ELSE       TAKER_AMOUNT_FILLED / 1e6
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
    CAST(day AS date) AS date,
    MAX(open_interest) AS open_interest
  FROM {{ ref("fact_polymarket_oi") }}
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
