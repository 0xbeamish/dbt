{{
    config(
        materialized="table",
        snowflake_warehouse="RWA",
    )
}}

{#
    Superstate Opening Bell tokenized stocks on Solana (FWDI, GLXY, HSDT).
    Prices from GOLD.EQUITIES (symbol matches ticker directly).
#}

WITH daily_supply AS (
    SELECT
        b.balance_date AS date
        , t.symbol
        , SUM(b.amount) AS supply_native
    FROM {{ source("SOLANA_FLIPSIDE", "fact_token_daily_balances") }} b
    INNER JOIN {{ ref("superstate_opening_bell_tokens") }} t
        ON b.mint = t.address
    WHERE b.amount > 0
    GROUP BY 1, 2
)

, equity_prices AS (
    SELECT date, ticker, MAX(close) AS price
    FROM GOLD.EQUITIES.GOLD_EQUITIES_PRICE_HISTORICAL_DATA
    GROUP BY date, ticker
)

, with_price AS (
    SELECT
        s.date
        , 'solana' AS chain
        , s.symbol
        , ep.price
        , s.supply_native
    FROM daily_supply s
    LEFT JOIN equity_prices ep
        ON s.date = ep.date
        AND s.symbol = ep.ticker
)

, with_filled_price AS (
    SELECT
        date
        , chain
        , symbol
        , COALESCE(price, LAG(price) IGNORE NULLS OVER (PARTITION BY symbol ORDER BY date)) AS price
        , supply_native
    FROM with_price
)

SELECT
    date
    , chain
    , symbol
    , price
    , supply_native
    , supply_native - LAG(supply_native) OVER (PARTITION BY symbol ORDER BY date) AS supply_native_net_change
    , ROUND(supply_native * price, 2) AS tvl
    , ROUND(supply_native * price, 2) - LAG(ROUND(supply_native * price, 2)) OVER (PARTITION BY symbol ORDER BY date) AS tvl_net_change
FROM with_filled_price
WHERE price IS NOT NULL
