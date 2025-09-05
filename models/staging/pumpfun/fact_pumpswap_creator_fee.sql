{{
    config(
        materialized="table",
        snowflake_warehouse="PUMPFUN",
    )
}}


WITH raw_fee AS (
    SELECT 
        block_timestamp::date AS date,
        quote_mint,
        creator_fee_basis_points / 1e9 AS amount_raw,
    FROM {{ ref("fact_pumpswap_trades") }}
),
prices AS (
    SELECT
        DATE_TRUNC('day', hour)::date AS date,
        token_address AS mint,
        AVG(price) AS daily_price
    FROM {{ source("SOLANA_FLIPSIDE_PRICE", "ez_prices_hourly") }}
    WHERE blockchain = 'solana'
    GROUP BY 1,2
),
fees_usd AS (
    SELECT
        f.date,
        f.quote_mint,
        SUM(f.amount_raw * p.daily_price) AS creator_fee_usd
    FROM raw_fee f
    LEFT JOIN prices p
      ON f.quote_mint = p.mint
     AND f.date = p.date
    GROUP BY 1,2
)
SELECT 
    fees_usd.date,
    SUM(creator_fee_usd) as creator_fee_usd
FROM fees_usd
GROUP BY date