{{
    config(
        materialized="table",
        snowflake_warehouse="JUPITER",
    )
}}

-- Each daily extraction contains the full cumulative history from the Jupiter Studio API.
-- We deduplicate by taking the most recent extraction per (date, quote_mint) to avoid
-- inflating fees by the number of extractions that contain each date.
WITH fees_raw AS (
  SELECT
    TO_DATE(SUBSTR(value:"date"::STRING, 1, 10), 'YYYY-MM-DD')    AS date,
    value:"quote_mint"::STRING                                    AS quote_mint,
    value:"total_protocol_fees"::NUMBER                           AS total_protocol_fees,
    value:"total_referral_fees"::NUMBER                           AS total_referral_fees,
    value:"total_trading_fees"::NUMBER                            AS total_trading_fees,
    value:"total_volume"::NUMBER                                  AS total_volume
  FROM {{ source('PROD_LANDING', 'raw_jupiter_studio_fees_revs') }},
       LATERAL FLATTEN(input => source_json)
  QUALIFY ROW_NUMBER() OVER (
    PARTITION BY date, quote_mint
    ORDER BY extraction_date DESC
  ) = 1
),
-- The Jupiter Studio API intermittently reports inflated SOL-denominated protocol fees
-- (e.g., fee/volume ratios of 5-17x instead of the normal ~0.2%). When fees exceed
-- volume (which is impossible in practice), we fall back to volume * median fee ratio
-- derived from clean historical data. Multipliers: protocol ~0.2%, referral ~0.03%, trading ~1%.
fees AS (
  SELECT
    date,
    quote_mint,
    CASE WHEN total_protocol_fees > total_volume THEN total_volume * 0.002 ELSE total_protocol_fees END AS total_protocol_fees,
    CASE WHEN total_protocol_fees > total_volume THEN total_volume * 0.0003 ELSE total_referral_fees END AS total_referral_fees,
    CASE WHEN total_protocol_fees > total_volume THEN total_volume * 0.01 ELSE total_trading_fees END AS total_trading_fees,
    total_volume
  FROM fees_raw
),
daily_price AS (
  SELECT
    DATE_TRUNC('day', hour)              AS date,
    token_address                        AS quote_mint,
    AVG(price)                           AS avg_usd_price,
    MAX(decimals)                        AS decimals
  FROM {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly')}}
  GROUP BY 1, 2
),
per_token_usd AS (
  SELECT
    f.date,
    f.quote_mint,
    -- convert from smallest unit then multiply by USD price
    (f.total_protocol_fees  / POWER(10, dp.decimals)) * dp.avg_usd_price  AS protocol_fees_usd,
    (f.total_referral_fees  / POWER(10, dp.decimals)) * dp.avg_usd_price  AS referral_fees_usd,
    (f.total_trading_fees   / POWER(10, dp.decimals)) * dp.avg_usd_price  AS trading_fees_usd,
    (f.total_volume         / POWER(10, dp.decimals)) * dp.avg_usd_price  AS volume_usd
  FROM fees f
  LEFT JOIN daily_price dp
    ON f.date = dp.date
   AND f.quote_mint = dp.quote_mint
)
SELECT
  date,
  SUM(protocol_fees_usd)  AS total_protocol_fees_usd,
  SUM(referral_fees_usd)  AS total_referral_fees_usd,
  SUM(trading_fees_usd)   AS total_jup_studio_revenue_usd,
  SUM(protocol_fees_usd) + SUM(referral_fees_usd) + SUM(trading_fees_usd) AS total_fees,
  SUM(volume_usd)         AS total_volume_usd
FROM per_token_usd
GROUP BY date
ORDER BY date
