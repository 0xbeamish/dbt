{{
    config(
        materialized="table",
        snowflake_warehouse="PUMPFUN",
    )
}}

WITH minted_raw AS (
  SELECT
    date,
    mint_address,
    total_supply
  FROM {{ ref("fact_pumpfun_coins_minted") }}
),
minted_daily AS (
  SELECT
    date,
    mint_address,
    MAX(total_supply) AS total_supply
  FROM minted_raw
  GROUP BY 1, 2
),
minted_token_list AS (
  SELECT DISTINCT mint_address FROM minted_daily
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
  FROM prices_by_day p
  JOIN minted_token_list l
    ON l.mint_address = p.TOKEN_ADDRESS
  LEFT JOIN minted_daily m
    ON m.mint_address = p.TOKEN_ADDRESS
   AND m.date = p.day
),
fdmc_per_day_per_token AS (
  SELECT
    s.day,
    1000000000 * p.daily_price AS fdmc
  FROM supply_per_token_day s
  JOIN prices_by_day p
    ON p.day = s.day
   AND p.TOKEN_ADDRESS = s.mint_address
),
daily_fdmc AS (
  SELECT
    day AS date,
    SUM(fdmc) AS aggregated_fdmc_usd
  FROM fdmc_per_day_per_token
  GROUP BY 1
),
date_spine AS (
  SELECT date
  FROM {{ ref("dim_date_spine") }}
  WHERE date BETWEEN DATE '2024-05-01' AND TO_DATE(SYSDATE()) - 1
)
SELECT
  d.date,
  COALESCE(f.aggregated_fdmc_usd, 0) AS aggregated_fdmc_usd
FROM date_spine d
LEFT JOIN daily_fdmc f
  ON f.date = d.date
ORDER BY d.date