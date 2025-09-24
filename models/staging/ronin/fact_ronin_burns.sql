{{
    config(
        materialized="incremental",
        unique_key="day",
        snowflake_warehouse="MEDIUM",
    )
}}

WITH calc AS (
  SELECT
    TO_DATE(BLOCK_TIMESTAMP) AS day,
    RECEIPT_GAS_USED::INT    AS gas_used
  FROM PC_DBT_DB.PROD.FACT_RONIN_TRANSACTIONS
  WHERE RECEIPT_GAS_USED IS NOT NULL
    AND TO_DATE(BLOCK_TIMESTAMP) > '2025-03-17'
    {% if is_incremental() %}
      AND TO_DATE(BLOCK_TIMESTAMP) > (SELECT DATEADD(day, -3, MAX(day)) FROM {{ this }})
    {% endif %}
),
daily AS (
  SELECT
    day,
    COUNT(*)                            AS tx_count,
    SUM(1000000000 * gas_used)          AS burned_wei,
    SUM((1000000000 * gas_used) / 1e18) AS burned_ron
  FROM calc
  GROUP BY day
)
SELECT
  day,
  tx_count,
  burned_wei,
  burned_ron,
  SUM(burned_wei)  OVER (ORDER BY day ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_burned_wei,
  SUM(burned_ron)  OVER (ORDER BY day ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_burned_ron
FROM daily
ORDER BY day