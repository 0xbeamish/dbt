{{
    config(
        materialized="table",
        unique_key="date",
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
      LOWER('fArUAncZwVbMimiWv5cPUfFsapdLd8QMXZE4VXqFagR'), -- uncreated
      LOWER('HoVhs7NAzcAaavr2tc2aaTynJ6kwhdfC2B2Z7EthKpeo'), -- foundation
      LOWER('HuBBhoS81jyHTKMbhz8B3iYa8HSNShnRwXRzPzmFFuFr'),
      LOWER('DmKR61BQk5zJTNCK9rrt8fM8HrDH6DSdE3Rt7sXKoAKb') -- partnership
    )
),

daily_balances AS (
  SELECT
    date,
    account_address,
    balance
  FROM latest_per_day
  WHERE rn = 1
),

dates AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date BETWEEN DATE '2021-02-19' AND TO_DATE(SYSDATE())
),

pivoted AS (
  SELECT
    d.date,
    MAX(CASE WHEN LOWER(b.account_address) = LOWER('fArUAncZwVbMimiWv5cPUfFsapdLd8QMXZE4VXqFagR') THEN b.balance END) AS uncreated,
    MAX(CASE WHEN LOWER(b.account_address) = LOWER('HoVhs7NAzcAaavr2tc2aaTynJ6kwhdfC2B2Z7EthKpeo') THEN b.balance END) AS foundation,
    MAX(CASE WHEN LOWER(b.account_address) = LOWER('HuBBhoS81jyHTKMbhz8B3iYa8HSNShnRwXRzPzmFFuFr')  THEN b.balance END) AS vested,
    MAX(CASE WHEN LOWER(b.account_address) = LOWER('DmKR61BQk5zJTNCK9rrt8fM8HrDH6DSdE3Rt7sXKoAKb') THEN b.balance END) AS partnership_fund
  FROM dates d
  LEFT JOIN daily_balances b
    ON d.date = b.date
  GROUP BY d.date
),

forward_filled AS (
  SELECT
    date,
    LAST_VALUE(uncreated  IGNORE NULLS) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS uncreated_ff,
    LAST_VALUE(foundation IGNORE NULLS) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS foundation_ff,
    LAST_VALUE(vested    IGNORE NULLS) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS vested_ff,
    LAST_VALUE(partnership_fund    IGNORE NULLS) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS partnership_fund_ff
  FROM pivoted
)

SELECT
  date,
  /* Issued Supply = 555,000,000 - uncreated - foundation */
  555000000
    - COALESCE(uncreated_ff, 0)
    - COALESCE(foundation_ff, 0)                   
    - COALESCE(partnership_fund_ff, 0)
    AS issued_supply
FROM forward_filled
ORDER BY date
