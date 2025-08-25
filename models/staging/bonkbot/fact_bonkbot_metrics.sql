{{
    config(
        materialized='table',
        unique_key='date',
        snowflake_warehouse='BONKBOT',
    )
}}

WITH bonk_burns AS (
  SELECT 
    BLOCK_TIMESTAMP::date AS date, 
    SUM(burn_amount / 1e5) AS bonk_burned,
    SUM(SUM(burn_amount / 1e5)) OVER (ORDER BY BLOCK_TIMESTAMP::date) AS cumulative_bonk_burned
  FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_burn_actions') }}
  WHERE LOWER(mint) = LOWER('DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263')
    AND LOWER(burn_authority) = LOWER('ZG98FUCjb8mJ824Gbs6RsgVmr1FhXb2oNiJHa2dwmPd')
  GROUP BY date
),
overall_burns AS (
  SELECT 
    BLOCK_TIMESTAMP::date AS date, 
    SUM(burn_amount / 1e5) AS bonk_burned,
    SUM(SUM(burn_amount / 1e5)) OVER (ORDER BY BLOCK_TIMESTAMP::date) AS cumulative_bonk_burned
  FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_burn_actions') }}
  WHERE LOWER(mint) = LOWER('DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263')
  GROUP BY date
),
bonk_buybacks AS (
  SELECT 
    BLOCK_TIMESTAMP::date AS date,
    SUM(SWAP_TO_AMOUNT_USD) AS bonk_buyback_usd
  FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
  WHERE LOWER(swapper) = LOWER('ZG98FUCjb8mJ824Gbs6RsgVmr1FhXb2oNiJHa2dwmPd')
    AND LOWER(SWAP_TO_MINT) = LOWER('DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263')
  GROUP BY date
),

transfers AS (
  SELECT 
    BLOCK_TIMESTAMP::date AS date, 
    mint AS token_address,
    COUNT(DISTINCT tx_from) AS dau,
    COUNT(*) AS txns
  FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
  WHERE LOWER(tx_to) = LOWER('ZG98FUCjb8mJ824Gbs6RsgVmr1FhXb2oNiJHa2dwmPd')
  GROUP BY date, mint
),

bonk_bot_inflows AS (
  SELECT
    t.date,
    SUM(t.amount * COALESCE(p.daily_price, 0)) AS bonk_bot_inflow_usd
  FROM (
    SELECT 
      BLOCK_TIMESTAMP::date AS date, 
      mint AS token_address,
      amount
    FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
    WHERE LOWER(tx_to) = LOWER('ZG98FUCjb8mJ824Gbs6RsgVmr1FhXb2oNiJHa2dwmPd')
  ) t
  LEFT JOIN (
    SELECT
      DATE_TRUNC('day', HOUR) AS price_date,
      TOKEN_ADDRESS,
      AVG(PRICE) AS daily_price
    FROM {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    WHERE BLOCKCHAIN = 'solana'
    GROUP BY 1, 2
  ) p
    ON t.token_address = p.token_address AND t.date = p.price_date
  WHERE (t.amount * COALESCE(p.daily_price, 0)) < 10000
  GROUP BY t.date
),

-- Create a unified date spine from all sources
all_dates AS (
  SELECT date
  FROM {{ ref('dim_date_spine') }}
  WHERE date BETWEEN DATE '2023-08-16' AND TO_DATE(SYSDATE())
)

SELECT
  d.date,
  COALESCE(b.bonk_burned, 0) AS bonk_burned,
  COALESCE(ob.bonk_burned, 0) AS overall_bonk_burned,
  COALESCE(bb.bonk_buyback_usd, 0) AS bonk_buyback,
  COALESCE(t.dau, 0) AS dau,
  COALESCE(t.txns, 0) AS txns,
  COALESCE(i.bonk_bot_inflow_usd, 0) AS fees,
  COALESCE(i.bonk_bot_inflow_usd, 0) * 100 AS volume,

FROM all_dates d
LEFT JOIN bonk_burns b ON d.date = b.date
LEFT JOIN bonk_buybacks bb ON d.date = bb.date
LEFT JOIN overall_burns ob ON d.date = ob.date
LEFT JOIN (
  SELECT date, SUM(dau) AS dau, SUM(txns) AS txns
  FROM transfers
  GROUP BY date
) t ON d.date = t.date
LEFT JOIN bonk_bot_inflows i ON d.date = i.date
ORDER BY d.date
