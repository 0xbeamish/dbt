{{
    config(
        materialized="incremental",
        incremental_strategy="delete+insert",
        unique_key=["date", "label", "symbol"],
        on_schema_change="append_new_columns",
        snowflake_warehouse="BACKED_FINANCE",
    )
}}

{#
    xStocks CEX & custody AUM — holdings on exchanges and custody providers.
    Tracks Kraken, Bybit, Gate.io, MEXC, Fireblocks per token per day.
    Wallet addresses sourced from Dune xStocks Official Dashboard + Flipside labels.
#}

WITH labeled_wallets AS (
    SELECT address, label, category
    FROM {{ ref("xstocks_labeled_wallets") }}
)

, equity_prices AS (
    SELECT date, ticker, MAX(close) AS price
    FROM GOLD.EQUITIES.GOLD_EQUITIES_PRICE_HISTORICAL_DATA
    {% if is_incremental() %}
    WHERE date >= (SELECT DATEADD('day', -7, MAX(date)) FROM {{ this }})
    {% endif %}
    GROUP BY date, ticker
)

, balances AS (
    SELECT
        b.balance_date AS date
        , lw.label
        , lw.category
        , xt.symbol
        , SUM(b.amount) AS balance_native
    FROM {{ source("SOLANA_FLIPSIDE", "fact_token_daily_balances") }} b
    INNER JOIN {{ ref("xstocks_tokens") }} xt
        ON b.mint = xt.address
    INNER JOIN labeled_wallets lw
        ON b.owner = lw.address
    WHERE b.amount > 0
    {% if is_incremental() %}
      AND b.balance_date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
    GROUP BY 1, 2, 3, 4
)

, with_price AS (
    SELECT
        bl.date
        , bl.label
        , bl.category
        , bl.symbol
        , bl.balance_native
        , COALESCE(
            ep.price
            , LAG(ep.price) IGNORE NULLS OVER (PARTITION BY bl.label, bl.symbol ORDER BY bl.date)
        ) AS price
    FROM balances bl
    LEFT JOIN equity_prices ep
        ON bl.date = ep.date
        AND LEFT(bl.symbol, LENGTH(bl.symbol) - 1) = ep.ticker
)

SELECT
    date
    , label
    , category
    , symbol
    , price
    , balance_native
    , ROUND(balance_native * price, 2) AS aum
FROM with_price
WHERE price IS NOT NULL
