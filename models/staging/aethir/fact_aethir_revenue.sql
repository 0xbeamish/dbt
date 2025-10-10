{{
    config(
        materialized="table",
        snowflake_warehouse="AETHIR",
    )
}}

WITH inflows AS (
  SELECT
      DATE(block_timestamp) AS dt,
      SUM(TRY_CAST(decoded_log:"amount"::STRING AS FLOAT) / 1e18) AS amount
  FROM {{source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs')}}
  WHERE LOWER(contract_address) = LOWER('0x226dc7d2aa1f9a565e82faf04772fdbbaf2da42d')
    AND event_name = 'DepositServiceFee'
  GROUP BY 1
),
prices AS (
  SELECT
      DATE_TRUNC('day', hour)::date AS dt,
      price
  FROM (
    SELECT
        hour,
        price,
        ROW_NUMBER() OVER (PARTITION BY DATE_TRUNC('day', hour) ORDER BY hour DESC) AS rn
    FROM {{source('ARBITRUM_FLIPSIDE_PRICE', 'ez_prices_hourly')}}
    WHERE LOWER(token_address) = LOWER('0xc87B37a581ec3257B734886d9d3a581F5A9d056c')
  ) x
  WHERE rn = 1
)
SELECT
  i.dt AS date,
  i.amount * p.price AS fees_usd,
  (i.amount * p.price) * 0.8 as revenue
FROM inflows i
LEFT JOIN prices p
  ON p.dt = i.dt
ORDER BY date