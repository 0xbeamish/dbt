{{
    config(
        materialized="table",
        snowflake_warehouse="BACKED_FINANCE",
    )
}}

{#
    xStocks price parity — compares on-chain DEX price to underlying equity price.
    Uses GOLD.EQUITIES for equity close and Flipside hourly prices for on-chain.
    Positive premium = token trades above NAV, negative = discount.
#}

WITH equity_prices AS (
    SELECT date, ticker, MAX(close) AS equity_close
    FROM GOLD.EQUITIES.GOLD_EQUITIES_PRICE_HISTORICAL_DATA
    GROUP BY date, ticker
)

, onchain_prices AS (
    SELECT
        DATE(p.hour) AS date
        , xt.symbol
        , AVG(p.price) AS onchain_avg
        , MIN(p.price) AS onchain_low
        , MAX(p.price) AS onchain_high
    FROM {{ source("SOLANA_FLIPSIDE_PRICE", "ez_prices_hourly") }} p
    INNER JOIN {{ ref("xstocks_tokens") }} xt
        ON p.token_address = xt.address
    WHERE p.price > 0
    GROUP BY 1, 2
)

SELECT
    oc.date
    , oc.symbol
    , oc.onchain_avg
    , oc.onchain_low
    , oc.onchain_high
    , ep.equity_close
    , ROUND(oc.onchain_avg - ep.equity_close, 4) AS premium_discount_usd
    , ROUND((oc.onchain_avg - ep.equity_close) / NULLIF(ep.equity_close, 0) * 100, 4) AS premium_discount_pct
FROM onchain_prices oc
LEFT JOIN equity_prices ep
    ON oc.date = ep.date
    AND LEFT(oc.symbol, LENGTH(oc.symbol) - 1) = ep.ticker
WHERE ep.equity_close IS NOT NULL
