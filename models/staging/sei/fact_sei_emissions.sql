{{
    config(
        materialized='table',
        snowflake_warehouse='SEI',
    )
}}

SELECT
  DATE_TRUNC(DAY, BLOCK_TIMESTAMP) as date,
  SUM(AMOUNT) / 1e6 as rewards_amount
FROM
    {{ source('SEI_FLIPSIDE_GOV', 'fact_staking_rewards') }}
WHERE BLOCK_TIMESTAMP >= '2023-08-15'
GROUP BY
  1
ORDER BY
  1 DESC
