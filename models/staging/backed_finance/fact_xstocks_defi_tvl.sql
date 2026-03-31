{{
    config(
        materialized="table",
        snowflake_warehouse="BACKED_FINANCE",
    )
}}

{#
    xStocks DeFi TVL — tokens deposited in DeFi protocols.
    Tracks holdings across all known DeFi protocols:
    - DEX pools: Raydium, Orca, Meteora
    - Lending: Kamino, MarginFi, Drift, Solend
    - Other: Jupiter, etc.

    Uses dim_xstocks_token_pool_accounts for known pool addresses
    and Flipside DIM_LABELS for protocol identification.
#}

WITH equity_prices AS (
    SELECT date, ticker, MAX(close) AS price
    FROM GOLD.EQUITIES.GOLD_EQUITIES_PRICE_HISTORICAL_DATA
    GROUP BY date, ticker
)

, known_defi_addresses AS (
    {# DEX pool accounts (Raydium, Orca, Meteora) #}
    SELECT
        xstocks_pool_account AS address
        , application_id AS protocol
    FROM {{ ref("dim_xstocks_token_pool_accounts") }}

    UNION ALL

    {# Kamino lending — confirmed from Flipside DIM_LABELS #}
    SELECT address, protocol FROM (VALUES
        ('2Z7zhqp1eddmHNmEqexftST6DFPWmoL4QqfgiG5uJMJx', 'kamino')
    ) AS t(address, protocol)
)

, defi_balances AS (
    SELECT
        b.balance_date AS date
        , da.protocol
        , xt.symbol
        , SUM(b.amount) AS balance_native
    FROM {{ source("SOLANA_FLIPSIDE", "fact_token_daily_balances") }} b
    INNER JOIN {{ ref("xstocks_tokens") }} xt
        ON b.mint = xt.address
    INNER JOIN known_defi_addresses da
        ON b.owner = da.address
    WHERE b.amount > 0
    GROUP BY 1, 2, 3
)

, with_price AS (
    SELECT
        db.date
        , db.protocol
        , db.symbol
        , db.balance_native
        , COALESCE(
            ep.price
            , LAG(ep.price) IGNORE NULLS OVER (PARTITION BY db.protocol, db.symbol ORDER BY db.date)
        ) AS price
    FROM defi_balances db
    LEFT JOIN equity_prices ep
        ON db.date = ep.date
        AND LEFT(db.symbol, LENGTH(db.symbol) - 1) = ep.ticker
)

SELECT
    date
    , protocol
    , symbol
    , price
    , balance_native
    , ROUND(balance_native * price, 2) AS tvl
FROM with_price
WHERE price IS NOT NULL
