{{
    config(
        materialized="table",
        snowflake_warehouse="FOUR_MEME",
    )
}}

WITH native AS (
  SELECT 
      DISTINCT tx_hash,
      block_timestamp::date AS date,
      SUM(amount_usd) AS fees,
      COUNT(DISTINCT tx_hash) as txns
  FROM {{ source("BSC_FLIPSIDE", "ez_native_transfers") }}
  WHERE lower(to_address) IN (
      '0x48735904455eda3aa9a0c9e43ee9999c795e30b9',
      '0x55d571b7475f4382c2a15d24a7c864ca679407c4',
      '0x60be34554f193f4f6862b0e12dc16ba30163d6d0',
      '0x31120f443365efa63330d2d962f537ae28f0d672',
      '0xf89b36b36a634745eefbbf17d5f777a494f8b6f7',
      '0xc1865a53609eaec415b530632f43f4297392b224'
  )
  AND lower(from_address) IN (
      '0x5c952063c7fc8610ffdb798152d69f0b9550762b',
      '0xec4549cadce5da21df6e6422d448034b5233bfbc'
  )
  GROUP BY 1,2
),
erc20 AS (
  SELECT 
      DISTINCT tx_hash,
      block_timestamp::date AS date,
      SUM(amount_usd) AS fees,
      COUNT(DISTINCT tx_hash) as txns
  FROM {{ source("BSC_FLIPSIDE", "ez_token_transfers") }}
  WHERE lower(to_address) IN (
      '0x48735904455eda3aa9a0c9e43ee9999c795e30b9',
      '0x55d571b7475f4382c2a15d24a7c864ca679407c4',
      '0x60be34554f193f4f6862b0e12dc16ba30163d6d0',
      '0x31120f443365efa63330d2d962f537ae28f0d672',
      '0xf89b36b36a634745eefbbf17d5f777a494f8b6f7',
      '0xc1865a53609eaec415b530632f43f4297392b224'
  )
  AND lower(from_address) IN (
      '0x5c952063c7fc8610ffdb798152d69f0b9550762b',
      '0xec4549cadce5da21df6e6422d448034b5233bfbc'
  )
  GROUP BY 1,2 
),
all_fees AS (
    SELECT date, tx_hash, fees, txns FROM native
  UNION
  SELECT date, tx_hash, fees, txns FROM erc20
)
SELECT
  date,
  SUM(fees) AS fees,
  SUM(fees) * 100 AS volume,
  SUM(txns) as trades
FROM (
  SELECT DISTINCT tx_hash, date, fees, txns
  FROM all_fees
)
GROUP BY 1
ORDER BY 1
