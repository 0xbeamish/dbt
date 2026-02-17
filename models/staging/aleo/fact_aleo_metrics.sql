{{
    config(
        materialized="table",
        snowflake_warehouse="ALEO",
        enabled=false,
    )
}}

WITH tx AS (
  SELECT
      block_timestamp::date AS date,
      COUNT(DISTINCT tx_id)               AS txns,
      COUNT(DISTINCT fee_payer)           AS dau,
      SUM(fee)                     AS fees
  FROM {{ source('ALEO_FLIPSIDE', 'fact_transactions') }}
  GROUP BY 1
),
bl AS (
  SELECT
      block_timestamp::date AS date,
      SUM((block_reward + puzzle_reward)/ 1e6) AS gross_emissions
  FROM {{ source('ALEO_FLIPSIDE', 'fact_blocks') }}
  GROUP BY 1
)
SELECT
    COALESCE(tx.date, bl.date) AS date,
    tx.txns,
    tx.dau,
    tx.fees,
    bl.gross_emissions
FROM tx
FULL OUTER JOIN bl USING (date)
ORDER BY 1
