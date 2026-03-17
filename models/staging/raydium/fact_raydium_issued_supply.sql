{{
    config(
        materialized="table",
        snowflake_warehouse="RAYDIUM",
    )
}}

WITH daily_balances AS (
  SELECT date, account_address, balance
  FROM {{ ref('fact_raydium_issued_supply_balances') }}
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
    LAST_VALUE(partnership_fund    IGNORE NULLS) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS partnership_fund_ff
  FROM pivoted
)

SELECT
  date,
  /* Issued Supply = 555,000,000 - uncreated - foundation */
  555000000
    - COALESCE(uncreated_ff, 0)
    - COALESCE(partnership_fund_ff, 0)
    AS issued_supply
FROM forward_filled
ORDER BY date
