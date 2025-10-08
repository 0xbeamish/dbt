{{
    config(
        materialized="table",
        snowflake_warehouse="FOUR_MEME",
    )
}}


WITH minted_raw AS (
  SELECT
    mint_address,
    MIN(date) AS date,
    1000000000 AS total_supply
  FROM {{ ref("fact_four_meme_coins_minted") }}
  GROUP BY 1
),
prices_by_day AS (
  SELECT
    DATE_TRUNC('day', hour)::date AS day,
    token_address,
    AVG(price) AS daily_price
  FROM {{ source("BSC_FLIPSIDE_PRICE", "ez_prices_hourly") }}
  GROUP BY 1, 2
),
fdmc_per_day_per_token AS (
  SELECT
    p.day,
    m.mint_address,
    m.total_supply * p.daily_price AS fdmc
  FROM prices_by_day p
  JOIN minted_raw m
    ON LOWER(m.mint_address) = LOWER(p.token_address)
  WHERE p.day >= m.date
  and m.total_supply * p.daily_price < 50000000000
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
  WHERE date BETWEEN '2024-07-03' AND TO_DATE(SYSDATE())
)
SELECT
  d.date,
  COALESCE(f.aggregated_fdmc_usd, 0) AS aggregated_fdmc_usd
FROM date_spine d
LEFT JOIN daily_fdmc f
  ON f.date = d.date
ORDER BY d.date