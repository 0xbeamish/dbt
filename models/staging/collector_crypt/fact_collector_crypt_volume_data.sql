{{
    config(
        materialized="incremental",
        unique_key="day",
        snowflake_warehouse="COLLECTOR_CRYPT",
    )
}}


WITH base_transfers AS (
  SELECT
    BLOCK_TIMESTAMP AS block_time,
    TX_ID,
    TX_FROM AS from_owner,
    TX_TO AS to_owner,
    MINT AS token_mint_address,
    AMOUNT
  FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
  WHERE MINT = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'
    {% if is_incremental() %}
        AND BLOCK_TIMESTAMP >= (select dateadd('day', -3, max(day)) from {{ this }})
    {% else %}
        AND BLOCK_TIMESTAMP >= DATEADD(year, -1, SYSDATE())
    {% endif %}
),

buyback AS (
  SELECT
    DATE_TRUNC('day', block_time) AS day,
    SUM(AMOUNT) AS volume
  FROM base_transfers
  WHERE from_owner = 'GachazZscHZ5bn3vnq1yEC4zpYdhAYJBzuKJwSJksc9z'
    AND to_owner <> 'DFEstpYN3fsz93AC9v2ujzPPngPgodqH2xxopuyfSsAE'
  GROUP BY 1
),

gacha_in AS (
  SELECT
    DATE_TRUNC('day', block_time) AS day,
    SUM(AMOUNT) AS volume
  FROM base_transfers
  WHERE to_owner = 'GachazZscHZ5bn3vnq1yEC4zpYdhAYJBzuKJwSJksc9z'
    AND from_owner <> 'DFEstpYN3fsz93AC9v2ujzPPngPgodqH2xxopuyfSsAE'
  GROUP BY 1
),

gacha_volume AS (
  SELECT
    COALESCE(b.day, g.day) AS day,
    COALESCE(b.volume, 0) + COALESCE(g.volume, 0) AS gacha_volume
  FROM buyback b
  FULL OUTER JOIN gacha_in g ON b.day = g.day
),

mktplace_day AS (
  SELECT
    DATE_TRUNC('day', block_time) AS day,
    SUM(AMOUNT) AS mktplace_vol
  FROM base_transfers
  WHERE to_owner = 'DQPERZ9e86pNJ4mhUnCEP8V75yxZofsipoVrRWT5Wdxd'
  GROUP BY 1
)

SELECT
  COALESCE(g.day, m.day) AS day,
  COALESCE(g.gacha_volume, 0) AS gacha_volume,
  COALESCE(m.mktplace_vol, 0) AS mktplace_vol,
  COALESCE(g.gacha_volume, 0) + COALESCE(m.mktplace_vol, 0) as total_volume
FROM gacha_volume g
FULL OUTER JOIN mktplace_day m ON g.day = m.day
