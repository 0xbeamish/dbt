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

volume_raw AS (
  SELECT
    DATE_TRUNC('day', FILL_TIMESTAMP) AS date,
    ORDER_ID,
    MAX(
      CASE
        WHEN LOWER(TO_VARCHAR(MAKER_ASSET_ID)) IN ('0','0x0') THEN maker_amount_filled
        ELSE taker_amount_filled
      END
    ) / 1e6 AS volume
  FROM {{ ref("fact_polymarket_order_filled") }}
  GROUP BY 1, 2
),

volume AS (
  SELECT
    date,
        SUM(volume) AS volume,
        COUNT(*) AS unique_orders
    FROM volume_raw
    GROUP BY date
    ORDER BY date DESC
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
  v.volume,
  t.txns,
  o.open_interest
FROM trades t
LEFT JOIN dau d USING (date)
LEFT JOIN volume v USING (date)
LEFT JOIN oi o USING (date)
