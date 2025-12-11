{{
    config(
        materialized="table",
        snowflake_warehouse="DECENTRALAND",
    )
}}


WITH date_spine AS (
  SELECT date
  FROM {{ ref("dim_date_spine") }}
  WHERE date BETWEEN DATE '2017-08-01' AND TO_DATE(SYSDATE())
),
burns AS (
    SELECT 
       BLOCK_TIMESTAMP::date AS date,
       SUM(TRY_CAST(decoded_log:"value"::string AS FLOAT)) / 1e18 AS burned_mana
    FROM {{ source("ETHEREUM_FLIPSIDE", "ez_decoded_event_logs") }}
    WHERE LOWER(contract_address) = LOWER('0x0f5d2fb29fb7d3cfee444a200298f468908cc942')
      AND event_name = 'Burn'
    GROUP BY 1
),
addresses AS (
  SELECT LOWER(column1) AS user_address
  FROM VALUES
    ('0x7a3abf8897f31b56f09c6f69d074a393a905c1ac'), -- dao vesting
    ('0xa3a90cacfd83ea4b114d5d7a24b54b42f670af94'), -- foundation
    ('0x9a6ebe7e2a7722f8200d0ffb63a1f6406a0d7dce') -- dao agent
),
daily_median AS (
  SELECT
    block_timestamp::date AS date,
    LOWER(user_address)   AS user_address,
    MEDIAN(balance) / 1e18 AS balance
  FROM {{ source("ETHEREUM_FLIPSIDE", "fact_token_balances") }}
  WHERE LOWER(contract_address) = LOWER('0x0f5d2fb29fb7d3cfee444a200298f468908cc942')
    AND LOWER(user_address) IN (SELECT user_address FROM addresses)
  GROUP BY 1, 2
),
grid AS (
  SELECT ds.date, a.user_address
  FROM date_spine ds
  CROSS JOIN addresses a
),
team AS (
    SELECT 
        DATE::date as date,  
        TEAM::float as team_balance  
    FROM {{ ref('decentraland_daily_supply_data') }}
),
filled AS (
  SELECT
    g.date,
    g.user_address,
    LAST_VALUE(dm.balance) IGNORE NULLS OVER (
      PARTITION BY g.user_address
      ORDER BY g.date
      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS balance_ff
  FROM grid g
  LEFT JOIN daily_median dm ON dm.date = g.date AND dm.user_address = g.user_address
    
)
SELECT
  filled.date,
  SUM(COALESCE(filled.balance_ff, 0)) AS total_bal, --fdn bal
  SUM(COALESCE(b.burned_mana, 0)) OVER (
    ORDER BY filled.date 
    ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
  ) AS cumulative_burned_mana,
  2805886393 - SUM(COALESCE(b.burned_mana, 0)) OVER (
    ORDER BY filled.date 
    ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
  ) AS total_supply_native,
  2805886393 - SUM(COALESCE(filled.balance_ff, 0)) - SUM(COALESCE(b.burned_mana, 0)) OVER (
    ORDER BY filled.date 
    ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
  ) AS outstanding_supply_native,
  LAST_VALUE(team_balance) IGNORE NULLS OVER (
      ORDER BY filled.date 
      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS team_unlocked,
    2805886393 - SUM(COALESCE(filled.balance_ff, 0)) - SUM(COALESCE(b.burned_mana, 0)) OVER (
    ORDER BY filled.date 
    ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
  ) + LAST_VALUE(team_balance) IGNORE NULLS OVER (
      ORDER BY filled.date 
      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) - 375578942.0000013 AS circulating_supply_native,
FROM filled
LEFT JOIN burns b ON b.date = filled.date
LEFT JOIN team t ON t.date = filled.date
GROUP BY filled.date, b.burned_mana, t.team_balance
ORDER BY 1