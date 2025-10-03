{{
    config(
        materialized="table",
        snowflake_warehouse="EDGEX",
    )
}}


SELECT
  BLOCK_TIMESTAMP::DATE AS date,
  SUM(amount) AS daily_flow,
  SUM(SUM(amount)) OVER (ORDER BY CAST(BLOCK_TIMESTAMP AS DATE)) AS tvl
FROM {{ ref('fact_edgex_transfers') }}
GROUP BY 1
ORDER BY 1 DESC