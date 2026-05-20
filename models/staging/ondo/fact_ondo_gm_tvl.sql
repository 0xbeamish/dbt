{{
    config(
        materialized="table",
        snowflake_warehouse="ONDO"
    )
}}

{# Ethereum TVL — derived from cumulative mint/burn trades #}
WITH trades AS (
    SELECT *
    FROM {{ ref("fact_ondo_gm_stock_trades") }}
)

, prices AS (
    SELECT
        DATE_TRUNC(DAY, timestamp) AS date
        , symbol
        , close AS price
    FROM {{ ref("fact_ondo_gm_ohlc_data") }}
)

, eth_tvl_cte AS (
    WITH mints AS (
        SELECT
            DATE_TRUNC(DAY, block_timestamp) AS date
            , chain
            , symbol
            , SUM(quantity) AS quantity
        FROM trades
        WHERE side = 0
        GROUP BY 1, 2, 3
    )

    , redemptions AS (
        SELECT
            DATE_TRUNC(DAY, block_timestamp) AS date
            , chain
            , symbol
            , SUM(quantity) * -1 AS quantity
        FROM trades
        WHERE side = 1
        GROUP BY 1, 2, 3
    )

    , unioned AS (
        SELECT * FROM mints
        UNION ALL
        SELECT * FROM redemptions
    )

    , aggregated AS (
        SELECT
            u.date
            , u.chain
            , u.symbol
            , p.price
            , SUM(u.quantity) AS quantity
        FROM unioned u
        LEFT JOIN prices p
            ON u.date = p.date
            AND u.symbol = p.symbol
        GROUP BY 1, 2, 3, 4
    )

    , culm_supply AS (
        SELECT
            date
            , chain
            , symbol
            , price
            , SUM(quantity) OVER (PARTITION BY symbol ORDER BY date) AS quantity
        FROM aggregated
    )

    SELECT
        *
        , ROUND(quantity * price, 2) AS tvl
    FROM culm_supply
)

{# BSC TVL — derived from holder balance snapshots #}
, bsc_balances AS (
    SELECT
        date
        , 'bsc' AS chain
        , token AS symbol
        , SUM(balance_native) AS supply_native
    FROM {{ ref("fact_ondo_bsc_address_balances") }}
    WHERE balance_native > 0
      AND UPPER(token) NOT LIKE 'T-%'
    GROUP BY 1, 2, 3
)

, bsc_tvl AS (
    SELECT
        b.date
        , b.chain
        , b.symbol
        , p.price
        , b.supply_native AS quantity
        , ROUND(b.supply_native * p.price, 2) AS tvl
    FROM bsc_balances b
    LEFT JOIN prices p
        ON b.date = p.date
        AND b.symbol = p.symbol
)

{# Solana TVL — derived from holder balance snapshots, mirrors BSC #}
, solana_balances AS (
    SELECT
        date
        , 'solana' AS chain
        , token AS symbol
        , SUM(balance_native) AS supply_native
    FROM {{ ref("fact_ondo_solana_address_balances") }}
    WHERE balance_native > 0
      AND UPPER(token) NOT LIKE 'T-%'
    GROUP BY 1, 2, 3
)

, solana_tvl AS (
    SELECT
        b.date
        , b.chain
        , b.symbol
        , p.price
        , b.supply_native AS quantity
        , ROUND(b.supply_native * p.price, 2) AS tvl
    FROM solana_balances b
    LEFT JOIN prices p
        ON b.date = p.date
        AND b.symbol = p.symbol
)

{# HyperEVM TVL — derived from holder balance snapshots, mirrors BSC/Solana #}
, hyperevm_balances AS (
    SELECT
        date
        , 'hyperevm' AS chain
        , token AS symbol
        , SUM(balance_native) AS supply_native
    FROM {{ ref("fact_ondo_hyperevm_address_balances") }}
    WHERE balance_native > 0
      AND UPPER(token) NOT LIKE 'T-%'
    GROUP BY 1, 2, 3
)

, hyperevm_tvl AS (
    SELECT
        b.date
        , b.chain
        , b.symbol
        , p.price
        , b.supply_native AS quantity
        , ROUND(b.supply_native * p.price, 2) AS tvl
    FROM hyperevm_balances b
    LEFT JOIN prices p
        ON b.date = p.date
        AND b.symbol = p.symbol
)

{# Combine Ethereum + BSC + Solana + HyperEVM into unified date spine #}
, all_chains AS (
    SELECT date, chain, symbol, price, quantity, tvl FROM eth_tvl_cte
    UNION ALL
    SELECT date, chain, symbol, price, quantity, tvl FROM bsc_tvl
    UNION ALL
    SELECT date, chain, symbol, price, quantity, tvl FROM solana_tvl
    UNION ALL
    SELECT date, chain, symbol, price, quantity, tvl FROM hyperevm_tvl
)

, all_chain_symbols AS (
    SELECT DISTINCT chain, symbol FROM all_chains
)

, min_dates AS (
    SELECT MIN(DATE_TRUNC(DAY, block_timestamp)) AS min_date FROM trades
    UNION ALL
    SELECT MIN(date) AS min_date FROM bsc_balances
    UNION ALL
    SELECT MIN(date) AS min_date FROM solana_balances
    UNION ALL
    SELECT MIN(date) AS min_date FROM hyperevm_balances
)

, date_spine AS (
    SELECT ds.date, t.chain, t.symbol
    FROM {{ ref("dim_date_spine") }} ds
    CROSS JOIN all_chain_symbols t
    WHERE ds.date >= (SELECT MIN(min_date) FROM min_dates)
      AND ds.date < to_date(sysdate())
)

SELECT
    ds.date
    , ds.chain
    , ds.symbol
    , t.price
    , COALESCE(
        t.tvl
        , LAG(t.tvl) IGNORE NULLS OVER (PARTITION BY ds.chain, ds.symbol ORDER BY ds.date)
    ) AS tvl
    , COALESCE(
        t.tvl - LAG(t.tvl) IGNORE NULLS OVER (PARTITION BY ds.chain, ds.symbol ORDER BY ds.date)
        , 0
    ) AS tvl_net_change
    , COALESCE(
        t.quantity
        , LAG(t.quantity) IGNORE NULLS OVER (PARTITION BY ds.chain, ds.symbol ORDER BY ds.date)
    ) AS supply_native
    , COALESCE(
        t.quantity - LAG(t.quantity) IGNORE NULLS OVER (PARTITION BY ds.chain, ds.symbol ORDER BY ds.date)
        , 0
    ) AS supply_native_net_change
FROM date_spine ds
LEFT JOIN all_chains t USING (date, chain, symbol)
