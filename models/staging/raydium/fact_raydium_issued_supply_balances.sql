{{
    config(
        materialized="incremental",
        unique_key=["date", "account_address"],
        incremental_strategy="merge",
        snowflake_warehouse="RAYDIUM",
    )
}}

WITH latest_per_day AS (
  SELECT
    BLOCK_TIMESTAMP::date AS date,
    LOWER(ACCOUNT_ADDRESS) AS account_address,
    BALANCE::float AS balance,
    ROW_NUMBER() OVER (
      PARTITION BY LOWER(ACCOUNT_ADDRESS), BLOCK_TIMESTAMP::date
      ORDER BY BLOCK_TIMESTAMP DESC
    ) AS rn
  FROM {{ source("SOLANA_FLIPSIDE", "fact_token_balances") }}
  WHERE LOWER(MINT) = LOWER('4k3Dyjzvzp8eMZWUXbBCjEvwSkkk59S5iCNLY3QrkX6R')
    AND LOWER(ACCOUNT_ADDRESS) IN (
      LOWER('fArUAncZwVbMimiWv5cPUfFsapdLd8QMXZE4VXqFagR'), -- mining reserve
      LOWER('DmKR61BQk5zJTNCK9rrt8fM8HrDH6DSdE3Rt7sXKoAKb') -- partnership
    )
    {% if is_incremental() %}
    AND BLOCK_TIMESTAMP >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
)

SELECT date, account_address, balance
FROM latest_per_day
WHERE rn = 1
