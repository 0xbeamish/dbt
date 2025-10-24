{{ config(materialized="table", snowflake_warehouse="BACKED_FINANCE") }}

WITH 
    onchain_prices AS (
        WITH base AS (
            SELECT
                DATE(DATEADD('hour', -4, eph.hour)) AS est_date,        -- convert UTC → EST
                EXTRACT(HOUR FROM DATEADD('hour', -4, eph.hour)) AS est_hour,
                eph.token_address,
                eph.symbol,
                eph.name,
                eph.price
            FROM {{source("SOLANA_FLIPSIDE_PRICE", "ez_prices_hourly")}} eph
            INNER JOIN {{ ref("xstocks_tokens") }} x
                ON LOWER(eph.token_address) = LOWER(x.address)
        )
        SELECT
            est_date AS date,
            symbol AS token, 
            MIN(price) AS tokenized_low,
            MAX(price) AS tokenized_high,
            MAX(CASE WHEN est_hour = 9  THEN COALESCE(price, 0) END) AS tokenized_open,   -- 9 AM EST
            MAX(CASE WHEN est_hour = 17 THEN COALESCE(price, 0) END) AS tokenized_close   -- 5 PM EST
        FROM base
        GROUP BY 1,2
    )
    , equity_prices AS (
        WITH tickers AS (SELECT DISTINCT REGEXP_REPLACE(LOWER(token), 'x$', '') AS ticker FROM onchain_prices)
        SELECT 
            date
            , e.ticker
            , low AS equity_low
            , high AS equity_high
            , open AS equity_open
            , close AS equity_close
        FROM {{ref("fact_equities_price")}} e
        INNER JOIN tickers t
            ON LOWER(e.ticker) = LOWER(t.ticker)
    )
    , date_spine AS (
        SELECT
            date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM onchain_prices)
          AND date < TO_DATE(SYSDATE())
    )
SELECT
    ds.date
    , o.token AS token
    , o.tokenized_low AS tokenized_low
    , o.tokenized_high AS tokenized_high
    , o.tokenized_open AS tokenized_open
    , o.tokenized_close AS tokenized_close
    , e.equity_low AS equity_low
    , e.equity_high AS equity_high
    , e.equity_open AS equity_open
    , e.equity_close AS equity_close
FROM date_spine ds
LEFT JOIN onchain_prices o
    ON ds.date = o.date
LEFT JOIN equity_prices e
    ON ds.date = e.date AND LOWER(REGEXP_REPLACE(LOWER(o.token), 'x$', '')) = LOWER(e.ticker)