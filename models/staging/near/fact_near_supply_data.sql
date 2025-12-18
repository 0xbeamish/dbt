
{{
    config(
        materialized="table",
        snowflake_warehouse="NEAR",
    )
}}

WITH date_spine AS (
  SELECT date
  FROM {{ ref('dim_date_spine') }}
  WHERE date BETWEEN DATE '2021-01-05' AND to_date(sysdate())
),

total_supply_data AS (
  SELECT
      block_timestamp::date AS date,
      MAX(TRY_CAST(header:"total_supply"::string AS FLOAT) / 1e24) AS total_supply
  FROM {{ source('NEAR_FLIPSIDE', 'fact_blocks') }}
  GROUP BY 1
),

foundation_accounts AS (
  SELECT near_foundation_addresses AS account_id
  FROM PC_DBT_DB.PROD.near_foundation_addresses
),

locked_supply_raw AS (
  SELECT
      epoch_date AS date,
      SUM(COALESCE(lockup_liquid,0)) AS locked_total
  FROM {{ source('NEAR_FLIPSIDE', 'ez_native_daily_balances') }}
  WHERE account_id NOT IN (SELECT account_id FROM foundation_accounts)
  GROUP BY 1
),

balances_clean AS (
  SELECT
      epoch_date AS date,
      account_id,
      COALESCE(liquid,0)                                   AS liquid_,
      COALESCE(staked,0)                                   AS staked_,
      GREATEST(COALESCE(unstaked_not_liquid,0) - COALESCE(storage_usage,0), 0) AS unl_cooldown_,
      GREATEST(COALESCE(reward,0), 0)                      AS reward_,                
      COALESCE(lockup_liquid,0)                            AS l_liquid_,
      COALESCE(lockup_staked,0)                            AS l_staked_,
      GREATEST(COALESCE(lockup_unstaked_not_liquid,0) - COALESCE(storage_usage,0), 0) AS l_unl_cooldown_,
      GREATEST(COALESCE(lockup_reward,0), 0)               AS l_reward_                
  FROM {{ source('NEAR_FLIPSIDE', 'ez_native_daily_balances') }}
),

foundation_balances_raw AS (
  SELECT
      date,
      SUM(
          liquid_
        + staked_
        + unl_cooldown_
        + reward_
        + l_liquid_
        + l_staked_
        + l_unl_cooldown_
        + l_reward_
      ) AS foundation_total
  FROM balances_clean
  WHERE account_id IN (SELECT account_id FROM foundation_accounts)
  GROUP BY 1
),

aligned AS (
  SELECT
      d.date,
      t.total_supply,
      l.locked_total,
      f.foundation_total
  FROM date_spine d
  LEFT JOIN total_supply_data t ON t.date = d.date
  LEFT JOIN locked_supply_raw l ON l.date = d.date
  LEFT JOIN foundation_balances_raw f ON f.date = d.date
),

ff AS (
  SELECT
      date,
      LAST_VALUE(total_supply IGNORE NULLS) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS total_supply,
      LAST_VALUE(locked_total IGNORE NULLS) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS locked_total,
      LAST_VALUE(foundation_total IGNORE NULLS) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS foundation_total
  FROM aligned
)

SELECT
    date,
    total_supply,
    COALESCE(foundation_total, 347085923.21) AS foundation_total_est, -- we hardcode 347,085,923.21 as foundation balance prior to 2023-01-01 (see foundation_balances_raw above) since we don't have the foundation balance prior to 2023-01-01
    COALESCE(locked_total, 12981943.51) AS locked_total_est, -- we hardcode 12,981,943.51 as locked balance prior to 2023-01-01 (see locked_supply_raw above) since we don't have the locked balance prior to 2023-01-01
    (total_supply - COALESCE(locked_total_est,0) - COALESCE(foundation_total_est,0)) AS circulating_supply,
    (total_supply - COALESCE(foundation_total_est,0)) AS issued_supply
FROM ff
WHERE total_supply IS NOT NULL
ORDER BY date