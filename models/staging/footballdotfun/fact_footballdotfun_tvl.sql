{{config(
    materialized = 'table',
    snowflake_warehouse = 'FOOTBALLDOTFUN'
)}}


WITH params AS (
  SELECT
    LOWER('0x9da1bB4e725ACc0d96010b7cE2A7244Cda446617') AS addr,
    0.0::FLOAT AS starting_balance_usd
),
tx AS (
  SELECT
    t.BLOCK_TIMESTAMP::DATE AS date,
    CASE
      WHEN LOWER(t.to_address) = p.addr   THEN COALESCE(t.amount_usd, 0)
      WHEN LOWER(t.from_address) = p.addr THEN -COALESCE(t.amount_usd, 0)
      ELSE 0
    END AS signed_amount_usd
  FROM {{ source('BASE_FLIPSIDE', 'ez_token_transfers') }} t
  CROSS JOIN params p
  WHERE t.symbol = 'USDC'
    AND (LOWER(t.to_address) = p.addr OR LOWER(t.from_address) = p.addr)
),
daily AS (
  SELECT
    date,
    SUM(signed_amount_usd) AS net_flow_usd
  FROM tx
  GROUP BY 1
),
date_spine AS (
  SELECT date
  FROM PC_DBT_DB.PROD.DIM_DATE_SPINE
  WHERE date BETWEEN (SELECT MIN(date) FROM tx) AND to_date(sysdate())
)
SELECT
  ds.date,
  COALESCE(d.net_flow_usd, 0) AS net_flow_usd,
  (SELECT starting_balance_usd FROM params)
    + SUM(COALESCE(d.net_flow_usd, 0)) OVER (ORDER BY ds.date) AS tvl
FROM date_spine ds
LEFT JOIN daily d USING (date)
ORDER BY ds.date