{{ 
    config(
        materialized="table",
        snowflake_warehouse="ONDO"
    )
}}

WITH trades AS (
    SELECT *
    FROM {{ ref("fact_ondo_gm_stock_trades") }}
)

, date_spine AS (
    SELECT ds.date, t.chain, t.symbol
    FROM {{ ref("dim_date_spine") }} ds
    CROSS JOIN (SELECT DISTINCT chain, symbol FROM trades) t
    WHERE ds.date >= (SELECT MIN(block_timestamp) FROM trades) AND date < to_date(sysdate()) -- earliest trade
)

, prices AS (
    SELECT 
        DATE_TRUNC(DAY, timestamp) AS date
        , symbol
        , close AS price 
    FROM {{ ref("fact_ondo_gm_ohlc_data") }}
)

, tvl_cte AS (
    -- mints / buys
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
LEFT JOIN tvl_cte t USING (date, chain, symbol)