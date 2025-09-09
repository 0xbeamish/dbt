{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET",
    )
}}

WITH flows AS (
  SELECT
    block_timestamp::date AS day,
    CASE
      WHEN LOWER(to_address)   IN (
        LOWER('0x4D97DCd97eC945f40cF65F87097ACe5EA0476045'), -- Polymarket: Conditional Tokens
        LOWER('0x3A3BD7bb9528E159577F7C2e685CC81A765002E2') -- Polymarket: Collateral Token
      ) THEN amount
      WHEN LOWER(from_address) IN (
        LOWER('0x4D97DCd97eC945f40cF65F87097ACe5EA0476045'),
        LOWER('0x3A3BD7bb9528E159577F7C2e685CC81A765002E2')
      ) THEN -amount
      ELSE 0
    END AS signed_amount
  FROM {{ source("POLYGON_FLIPSIDE", "ez_token_transfers") }}
  WHERE LOWER(contract_address) = LOWER('0x2791Bca1f2de4661ED88A30C99A7a9449Aa84174') 
    AND (
      LOWER(to_address)   IN (LOWER('0x4D97DCd97eC945f40cF65F87097ACe5EA0476045'),
                              LOWER('0x3A3BD7bb9528E159577F7C2e685CC81A765002E2'))
      OR
      LOWER(from_address) IN (LOWER('0x4D97DCd97eC945f40cF65F87097ACe5EA0476045'),
                              LOWER('0x3A3BD7bb9528E159577F7C2e685CC81A765002E2'))
    )
),
daily_net AS (
  SELECT day, SUM(signed_amount) AS net_flow_usdc
  FROM flows
  GROUP BY day
)
SELECT
  day,
  SUM(net_flow_usdc) OVER (ORDER BY day ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS open_interest
FROM daily_net
ORDER BY day
