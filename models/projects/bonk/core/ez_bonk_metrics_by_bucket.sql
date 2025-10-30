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

WITH migrated_tokens_raw AS (
  SELECT
    decoded_instruction:accounts[1]:"pubkey"::string AS mint_address,
    DATE_TRUNC('day', block_timestamp)::date AS migration_day
  FROM {{ source('SOLANA_FLIPSIDE', 'fact_decoded_instructions') }}
  WHERE decoded_instruction:name::string = 'migrate_to_cpswap'
    AND decoded_instruction:accounts[3]:"pubkey"::string IN (
      'FfYek5vEz23cMkWsdJwG2oa6EphsvXSHrGpdALN4g6W1',
      'BuM6KDpWiTcxvrpXywWFiw45R2RNH8WURdvqoTDV1BW4'
    )
),
first_migrations AS (
  SELECT
    mint_address,
    MIN(migration_day) AS migration_day
  FROM migrated_tokens_raw
  GROUP BY 1
),
supply AS (
  SELECT
    mint_address,
    MAX(total_supply) AS total_supply,
    6 AS decimals
  FROM pc_dbt_db.prod.fact_bonk_coins_minted
  GROUP BY 1
),
migrated_tokens AS (
  SELECT
    m.mint_address,
    COALESCE(s.total_supply, 0) AS total_supply,
    COALESCE(s.decimals, 6) AS decimals,
    m.migration_day
  FROM first_migrations m
  LEFT JOIN supply s USING (mint_address)
),
date_spine AS (
  SELECT d.date
  FROM pc_dbt_db.prod.dim_date_spine d
  WHERE d.date BETWEEN DATE '2025-04-25' AND (TO_DATE(SYSDATE()) - 1)
),
daily_price_base AS (
  SELECT
    token_address,
    DATE_TRUNC('day', hour)::date AS date,
    price,
    ROW_NUMBER() OVER (PARTITION BY token_address, DATE_TRUNC('day', hour) ORDER BY hour DESC) AS rn
  FROM {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
  WHERE blockchain = 'solana'
),
daily_close AS (
  SELECT
    token_address,
    date,
    price AS close_price
  FROM daily_price_base
  WHERE rn = 1
),
token_calendar AS (
  SELECT
    mt.mint_address,
    mt.total_supply,
    mt.decimals,
    ds.date
  FROM migrated_tokens mt
  JOIN date_spine ds
    ON ds.date >= mt.migration_day
),
prices_joined AS (
  SELECT
    tc.mint_address,
    tc.total_supply,
    tc.decimals,
    tc.date,
    dc.close_price
  FROM token_calendar tc
  LEFT JOIN daily_close dc
    ON dc.token_address = tc.mint_address
   AND dc.date = tc.date
),
prices_ffill AS (
  SELECT
    mint_address,
    total_supply,
    decimals,
    date,
    LAST_VALUE(close_price IGNORE NULLS) OVER (
      PARTITION BY mint_address
      ORDER BY date
      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS price
  FROM prices_joined
),
fdmc_by_day AS (
  SELECT
    mint_address,
    date,
    (total_supply / POWER(10, decimals)) * COALESCE(price, 0) AS fdmc
  FROM prices_ffill
),
bucketed AS (
  SELECT
    date,
    CASE
      WHEN fdmc < 100000 THEN 'sub 100k'
      WHEN fdmc < 500000 THEN '100k to 500k'
      WHEN fdmc < 1000000 THEN '500k to 1m'
      WHEN fdmc < 10000000 THEN '1m to 10m'
      WHEN fdmc < 100000000 THEN '10m to 100m'
      ELSE '100m plus'
    END AS bucket
  FROM fdmc_by_day
),
bucket_map AS (
  SELECT column1 AS bucket, column2 AS ord
  FROM (VALUES
    ('sub 100k', 1),
    ('100k to 500k', 2),
    ('500k to 1m', 3),
    ('1m to 10m', 4),
    ('10m to 100m', 5),
    ('100m plus', 6)
  )
)
SELECT
  b.date,
  b.bucket,
  COUNT(*) AS token_count
FROM bucketed b
JOIN bucket_map m
  ON m.bucket = b.bucket
GROUP BY b.date, b.bucket, m.ord
ORDER BY b.date, m.ord
