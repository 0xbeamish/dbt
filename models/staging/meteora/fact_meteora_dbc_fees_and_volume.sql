{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
    )
}}


WITH latest AS (
  SELECT
    extraction_date,
    source_json
  FROM {{ source("PROD_LANDING", "raw_meteora_dbc_fees") }}
  QUALIFY ROW_NUMBER() OVER (ORDER BY extraction_date DESC) = 1
),
prices_daily AS (
  SELECT
    CAST(HOUR AS DATE)                           AS date,
    TOKEN_ADDRESS                                AS mint,
    MAX(SYMBOL)                                  AS symbol,
    MAX(DECIMALS)                                AS decimals,
    AVG(PRICE)                                   AS price_usd
  FROM {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
  WHERE TOKEN_ADDRESS IN (
    'So11111111111111111111111111111111111111112',
    'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v', 
    'JUPyiwrYJFskUPiHa7hkeR8VUtAeFoSYbKedZNsDvCN'
  )
  GROUP BY 1,2
),
flattened AS (
  SELECT
    TO_DATE(f.value:"date"::string)              AS date,
    f.value:"quote_mint"::string                 AS quote_mint,
    TO_NUMBER(f.value:"total_protocol_fees"::string) AS raw_total_protocol_fees,
    TO_NUMBER(f.value:"total_referral_fees"::string) AS raw_total_referral_fees,
    TO_NUMBER(f.value:"total_trading_fees"::string)  AS raw_total_trading_fees,
    TO_NUMBER(f.value:"total_volume"::string)        AS raw_total_volume
  FROM latest l,
       LATERAL FLATTEN(input => PARSE_JSON(l.source_json)) f
),
final AS (
  SELECT
    f.date,
    p.symbol,
    f.quote_mint,
    p.decimals,
    p.price_usd,

    (f.raw_total_volume        / POWER(10, p.decimals)) * p.price_usd AS total_volume_usd,
    (f.raw_total_trading_fees  / POWER(10, p.decimals)) * p.price_usd AS trading_fees_usd,
    (f.raw_total_protocol_fees / POWER(10, p.decimals)) * p.price_usd AS protocol_fees_usd,
    (f.raw_total_referral_fees / POWER(10, p.decimals)) * p.price_usd AS referral_fees_usd
  FROM flattened f
  JOIN prices_daily p
    ON p.date = f.date
   AND p.mint = f.quote_mint
  WHERE f.quote_mint IN (
    'So11111111111111111111111111111111111111112',
    'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v',
    'JUPyiwrYJFskUPiHa7hkeR8VUtAeFoSYbKedZNsDvCN'
  )
)
SELECT
  date,
  symbol,
  quote_mint,
  total_volume_usd,
  trading_fees_usd,
  protocol_fees_usd,
  referral_fees_usd,
  referral_fees_usd + protocol_fees_usd + trading_fees_usd as total_fees
FROM final
ORDER BY date