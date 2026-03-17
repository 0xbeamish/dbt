{{
    config(
        materialized='table',
        snowflake_warehouse='BONK',
    )
}}

WITH dates AS (
  SELECT date
  FROM {{ ref('dim_date_spine') }}
  WHERE date BETWEEN DATE '2023-01-01' AND to_date(sysdate())
),
filtered_balances AS (
  SELECT token_account, date, grp, balance
  FROM {{ ref('fact_bonk_supply_balances') }}
),
resolved_accounts AS (
  SELECT DISTINCT token_account, grp
  FROM filtered_balances
),
calendar AS (
  SELECT d.date, ra.token_account, ra.grp
  FROM dates d
  CROSS JOIN resolved_accounts ra
),
combined AS (
  SELECT c.date, c.token_account, c.grp, fb.balance
  FROM calendar c
  LEFT JOIN filtered_balances fb
    ON c.token_account = fb.token_account AND c.date = fb.date
),
filled AS (
  SELECT
    date,
    grp,
    LAST_VALUE(balance IGNORE NULLS) OVER (
      PARTITION BY token_account ORDER BY date
      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS carried_balance
  FROM combined
),
agg AS (
  SELECT
    date,
    grp,
    SUM(COALESCE(carried_balance,0)) AS bal
  FROM filled
  GROUP BY date, grp
),
pivoted AS (
  SELECT
    date,
    SUM(CASE WHEN grp = 'ec_vesting' THEN bal ELSE 0 END) AS ec_vesting_balance_bonk,
    SUM(CASE WHEN grp = 'other'      THEN bal ELSE 0 END) AS other_balance_bonk
  FROM agg
  GROUP BY date
),
bonk_burns_daily AS (
  SELECT BLOCK_TIMESTAMP::date AS date, SUM(burn_amount / 1e5) AS bonk_burned
  FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_burn_actions') }}
  WHERE LOWER(mint) = LOWER('DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263')
  GROUP BY BLOCK_TIMESTAMP::date
),
bonk_burns AS (
  SELECT
    date,
    SUM(bonk_burned) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_bonk_burned
  FROM bonk_burns_daily
)
SELECT
  p.date,
  100000000000000::NUMBER AS max_supply_native,
  COALESCE(b.cumulative_bonk_burned, 0) AS cumulative_bonk_burned,
  100000000000000 - COALESCE(b.cumulative_bonk_burned, 0) AS total_supply_native,
  COALESCE(p.other_balance_bonk, 0) AS other_balance_bonk,
  (100000000000000 - COALESCE(b.cumulative_bonk_burned, 0)) - COALESCE(p.other_balance_bonk, 0) AS issued_supply_native,
  COALESCE(p.ec_vesting_balance_bonk, 0) AS ec_vesting_balance_bonk,
  ((100000000000000 - COALESCE(b.cumulative_bonk_burned, 0)) - COALESCE(p.other_balance_bonk, 0)) - COALESCE(p.ec_vesting_balance_bonk, 0) AS circulating_supply_native
FROM pivoted p
LEFT JOIN bonk_burns b USING (date)
