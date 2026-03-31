{{
    config(
        materialized="table",
        snowflake_warehouse="RWA",
    )
}}

{# Remora Markets tokenized stocks on Solana (NVDAr, TSLAr, CRCLr, MSTRr, SPYr) #}

WITH daily_supply AS (
    SELECT
        b.balance_date AS date
        , t.symbol
        , SUM(b.amount) AS supply_native
    FROM {{ source("SOLANA_FLIPSIDE", "fact_token_daily_balances") }} b
    INNER JOIN {{ ref("remora_tokens") }} t
        ON b.mint = t.address
    WHERE b.amount > 0
    GROUP BY 1, 2
)

, prices AS (
    SELECT
        DATE(hour) AS date
        , t.symbol
        , AVG(p.price) AS price
    FROM {{ source("SOLANA_FLIPSIDE_PRICE", "ez_prices_hourly") }} p
    INNER JOIN {{ ref("remora_tokens") }} t
        ON p.token_address = t.address
    GROUP BY 1, 2
)

, with_filled_price AS (
    SELECT
        s.date
        , 'solana' AS chain
        , s.symbol
        , COALESCE(p.price, LAG(p.price) IGNORE NULLS OVER (PARTITION BY s.symbol ORDER BY s.date)) AS price
        , s.supply_native
    FROM daily_supply s
    LEFT JOIN prices p USING (date, symbol)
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
