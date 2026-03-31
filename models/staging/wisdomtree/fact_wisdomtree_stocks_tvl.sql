{{
    config(
        materialized="table",
        snowflake_warehouse="RWA",
    )
}}

{#
    WisdomTree tokenized stock/ETF funds on Ethereum.
    Note: Most WisdomTree supply lives on Stellar; Ethereum supply is minimal.
    Uses DTCC Token Factory ERC-20 contracts with mint/burn.
#}

WITH mint_burns AS (
    SELECT
        DATE(block_timestamp) AS date
        , contract_address
        , SUM(CASE WHEN from_address = '0x0000000000000000000000000000000000000000' THEN raw_amount / POW(10, 18) ELSE 0 END) AS mints_native
        , SUM(CASE WHEN to_address = '0x0000000000000000000000000000000000000000' THEN raw_amount / POW(10, 18) ELSE 0 END) AS burns_native
    FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
    WHERE contract_address IN (SELECT LOWER(address) FROM {{ ref("wisdomtree_stock_tokens") }})
      AND (
          from_address = '0x0000000000000000000000000000000000000000'
          OR to_address = '0x0000000000000000000000000000000000000000'
      )
    GROUP BY 1, 2
)

, date_token_spine AS (
    SELECT ds.date, dt.address AS contract_address, dt.symbol
    FROM {{ ref("dim_date_spine") }} ds
    CROSS JOIN {{ ref("wisdomtree_stock_tokens") }} dt
    WHERE ds.date >= (SELECT MIN(date) FROM mint_burns)
      AND ds.date < TO_DATE(SYSDATE())
)

, daily_flows AS (
    SELECT
        dts.date
        , dts.contract_address
        , dts.symbol
        , COALESCE(mb.mints_native, 0) - COALESCE(mb.burns_native, 0) AS net_flow_native
    FROM date_token_spine dts
    LEFT JOIN mint_burns mb
        ON dts.date = mb.date
        AND LOWER(dts.contract_address) = LOWER(mb.contract_address)
)

, cumulative_supply AS (
    SELECT
        date
        , contract_address
        , symbol
        , SUM(net_flow_native) OVER (PARTITION BY symbol ORDER BY date) AS supply_native
    FROM daily_flows
)

, prices AS (
    SELECT
        DATE(hour) AS date
        , wt.symbol
        , AVG(p.price) AS price
    FROM {{ source("ETHEREUM_FLIPSIDE_PRICE", "ez_prices_hourly") }} p
    INNER JOIN {{ ref("wisdomtree_stock_tokens") }} wt
        ON LOWER(p.token_address) = LOWER(wt.address)
    GROUP BY 1, 2
)

, with_filled_price AS (
    SELECT
        cs.date
        , 'ethereum' AS chain
        , cs.symbol
        , COALESCE(p.price, LAG(p.price) IGNORE NULLS OVER (PARTITION BY cs.symbol ORDER BY cs.date)) AS price
        , cs.supply_native
    FROM cumulative_supply cs
    LEFT JOIN prices p USING (date, symbol)
    WHERE cs.supply_native > 0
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
