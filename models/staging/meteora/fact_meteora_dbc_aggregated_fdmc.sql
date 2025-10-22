{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
    )
}}

WITH minted_raw AS (
  SELECT
    block_timestamp::date as date,
    coins_minted_address as mint_address,
    CASE 
      WHEN type = 'Believe' THEN 1000000000 
      WHEN type = 'Moonshot' THEN 1000000000 
      WHEN type = 'Bags' THEN 1000000000 
      WHEN type = 'Jup' THEN 100000000 
      WHEN type = 'Time.fun' THEN 100000 
      ELSE 1000000000
    END as total_supply,
    type
  FROM {{ ref("fact_meteora_dbc_coins_minted") }}
  WHERE coins_minted_address <> 'NJxAmP4tJZyRVaU5i2jG2ZmfguXzDjCQ67ZqRyBh111'
),
minted_token_list AS (
  SELECT DISTINCT mint_address, total_supply, type FROM minted_raw
),
prices_by_day AS (
  SELECT
    DATE_TRUNC('day', HOUR)::date AS day,
    TOKEN_ADDRESS,
    AVG(PRICE) AS daily_price
  FROM {{ source("SOLANA_FLIPSIDE_PRICE", "ez_prices_hourly") }}
  WHERE BLOCKCHAIN = 'solana'
  GROUP BY 1, 2
),
supply_per_token_day AS (
  SELECT
    p.day,
    p.TOKEN_ADDRESS AS mint_address,
    l.total_supply,
    l.type
  FROM prices_by_day p
  JOIN minted_token_list l
    ON lower(l.mint_address) = lower(p.TOKEN_ADDRESS)
  LEFT JOIN minted_raw m
    ON lower(m.mint_address) = lower(p.TOKEN_ADDRESS)
   AND m.date = p.day
),
fdmc_per_day_per_token AS (
  SELECT
    s.day,
    s.mint_address,
    s.total_supply * p.daily_price AS fdmc,
    s.type
  FROM supply_per_token_day s
  JOIN prices_by_day p
    ON p.day = s.day
   AND lower(p.TOKEN_ADDRESS) = lower(s.mint_address)
),
daily_fdmc AS (
  SELECT
    day AS date,
    type,
    SUM(fdmc) AS aggregated_fdmc_usd,
  FROM fdmc_per_day_per_token
  GROUP BY 1,2
),
date_spine AS (
  SELECT date
  FROM {{ ref("dim_date_spine") }}
  WHERE date BETWEEN DATE '2025-05-01' AND TO_DATE(SYSDATE()) - 1
)
SELECT
  d.date,
  f.type,
  COALESCE(f.aggregated_fdmc_usd, 0) AS aggregated_fdmc_usd
FROM date_spine d
LEFT JOIN daily_fdmc f
  ON f.date = d.date
ORDER BY d.date