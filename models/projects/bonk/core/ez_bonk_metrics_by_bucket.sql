{{
    config(
        materialized="table",
        snowflake_warehouse="BONK",
        database="BONK",
        schema="core",
        alias="ez_metrics_by_bucket",
        tags=["ez_metrics"]
    )
}}

WITH minted_tokens AS (
  SELECT
    MINT_ADDRESS,
    TOTAL_SUPPLY,
    DECIMALS
  FROM {{ ref('fact_bonk_coins_minted') }}
),

latest_prices AS (
  SELECT
    TOKEN_ADDRESS,
    PRICE,
    ROW_NUMBER() OVER (PARTITION BY TOKEN_ADDRESS ORDER BY HOUR DESC) AS rn
  FROM {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
  WHERE BLOCKCHAIN = 'solana'
),

latest_token_prices AS (
  SELECT
    TOKEN_ADDRESS,
    PRICE
  FROM latest_prices
  WHERE rn = 1
),

fdmc_per_token AS (
  SELECT
    m.MINT_ADDRESS,
    (m.TOTAL_SUPPLY / POWER(10, m.DECIMALS)) * COALESCE(p.PRICE, 0) AS fdmc
  FROM minted_tokens m
  LEFT JOIN latest_token_prices p
    ON m.MINT_ADDRESS = p.TOKEN_ADDRESS
),
date_spine AS (
  SELECT d.date
  FROM {{ ref('dim_date_spine') }} d
  WHERE d.date BETWEEN DATE '2025-08-21' AND (TO_DATE(SYSDATE()) - 1)
),
bucketed AS (
  SELECT
    ds.date AS date,
    CASE
      WHEN f.fdmc < 100000 THEN 'sub 100k'
      WHEN f.fdmc < 500000 THEN '100k to 500k'
      WHEN f.fdmc < 1000000 THEN '500k to 1m'
      WHEN f.fdmc < 10000000 THEN '1m to 10m'
      WHEN f.fdmc < 100000000 THEN '10m to 100m'
      ELSE '100m plus'
    END AS bucket
  FROM date_spine ds
  CROSS JOIN fdmc_per_token f
)

SELECT
  date,
  bucket,
  COUNT(*) AS token_count
FROM bucketed
GROUP BY 1, 2
ORDER BY
  date,
  CASE bucket
    WHEN 'sub 100k' THEN 1
    WHEN '100k to 500k' THEN 2
    WHEN '500k to 1m' THEN 3
    WHEN '1m to 10m' THEN 4
    WHEN '10m to 100m' THEN 5
    WHEN '100m plus' THEN 6
  END