{{
    config(
        materialized="incremental",
        unique_key="date",
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
        snowflake_warehouse="POLYMARKET"
    )
}}

{% set incremental_lookback_days = 7 %}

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

active_markets AS (
  SELECT
    fill_timestamp::date AS date,
    COUNT(DISTINCT condition_id) AS active_markets
  FROM {{ ref("fact_polymarket_order_filled") }}
  GROUP BY 1
),

oi AS (
  SELECT
    date,
    SUM(open_interest) AS open_interest
  FROM {{ ref("fact_polymarket_oi_by_category") }}
  GROUP BY 1
),

polygon_txns AS (
  {# Source from Flipside's raw POLYGON_FLIPSIDE.core.fact_transactions rather than the enriched
     fact_polygon_transactions_v2 (joins prices/balances/labels) — for a daily COUNT(*) the raw table
     is much narrower and avoids pulling polymarket into the v2 enrichment lineage. #}
  SELECT
    block_timestamp::date AS date,
    COUNT(*) AS polygon_txns
  FROM {{ source("POLYGON_FLIPSIDE", "fact_transactions") }}
  WHERE block_timestamp::date < to_date(sysdate())
  {% if is_incremental() %}
    {# Incremental: only scan the recent window. Historical rows are preserved by the date-keyed merge. #}
    AND block_timestamp::date >= (SELECT DATEADD(day, -{{ incremental_lookback_days }}, MAX(date)) FROM {{ this }})
  {% endif %}
  GROUP BY 1
)

SELECT
  t.date,
  d.dau,
  v.volume_notional as volume,
  t.txns,
  am.active_markets,
  o.open_interest,
  p.polygon_txns,
  CASE
    WHEN COALESCE(p.polygon_txns, 0) = 0 THEN NULL
    ELSE 100.0 * t.txns / p.polygon_txns
  END AS pct_of_polygon_txns
FROM trades t
LEFT JOIN dau d USING (date)
LEFT JOIN volume v USING (date)
LEFT JOIN active_markets am USING (date)
LEFT JOIN oi o USING (date)
LEFT JOIN polygon_txns p USING (date)
{% if is_incremental() %}
WHERE t.date >= (SELECT DATEADD(day, -{{ incremental_lookback_days }}, MAX(date)) FROM {{ this }})
{% endif %}
