{{
    config(
        materialized="table",
        snowflake_warehouse="LIDO"
    )
}}


WITH date_spine AS (
  SELECT date
  FROM {{ ref("dim_date_spine") }}
  WHERE date BETWEEN DATE '2021-01-01' AND TO_DATE(SYSDATE())
),
latest_dao_balances AS (
  SELECT 
    BLOCK_TIMESTAMP::date AS date,
    BALANCE / 1e18 AS dao_balance,
    ROW_NUMBER() OVER (PARTITION BY BLOCK_TIMESTAMP::date ORDER BY BLOCK_TIMESTAMP DESC) AS rn
  FROM {{ source("ETHEREUM_FLIPSIDE", "fact_token_balances" ) }}
  WHERE 
    LOWER(CONTRACT_ADDRESS) = LOWER('0x5a98fcbea516cf06857215779fd812ca3bef1b32') AND
    LOWER(USER_ADDRESS) IN (
        LOWER('0x3e40D73EB977Dc6a537aF587D48316feE66E9C8c')
        )
),
forward_filled_balances AS (
  SELECT 
    d.date,
    LAST_VALUE(l.dao_balance IGNORE NULLS) OVER (
      ORDER BY d.date 
      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS dao_balance
  FROM date_spine d
  LEFT JOIN (
    SELECT date, dao_balance 
    FROM latest_dao_balances 
    WHERE rn = 1
  ) l ON d.date = l.date
),
vesting_calc AS (
  SELECT
    d.date,
    CASE
      WHEN d.date < DATE '2021-12-17' THEN 0
      WHEN d.date >= DATE '2022-12-17' THEN 636802500
      ELSE 636802500 * DATEDIFF(day, DATE '2021-12-17', d.date) / 365.0
    END AS vested_tokens,
    636802500 - 
    CASE
      WHEN d.date < DATE '2021-12-17' THEN 0
      WHEN d.date >= DATE '2022-12-17' THEN 636802500
      ELSE 636802500 * DATEDIFF(day, DATE '2021-12-17', d.date) / 365.0
    END AS unvested_tokens
  FROM date_spine d
),
combined AS (
  SELECT 
    f.date,
    f.dao_balance,
    v.vested_tokens,
    v.unvested_tokens,
    1000000000 AS max_supply,
    1000000000 AS total_supply,
    1000000000 - f.dao_balance as issued_supply,
    1000000000 - f.dao_balance - v.unvested_tokens AS float
  FROM forward_filled_balances f
  JOIN vesting_calc v ON f.date = v.date
  WHERE f.dao_balance IS NOT NULL  
)
SELECT *
FROM combined
ORDER BY date
