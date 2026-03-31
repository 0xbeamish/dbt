{{
    config(
        materialized="table",
        snowflake_warehouse="RWA",
    )
}}

{#
    Dinari dShares TVL on Arbitrum.
    Derives supply from mint/burn token transfers (from/to zero address).
    Prices from GOLD.EQUITIES (underlying stock prices).
    Symbol mapping: strip trailing '.D' from dShare symbol to get equity ticker.
#}

WITH mint_burns AS (
    SELECT
        DATE(block_timestamp) AS date
        , contract_address
        , SUM(CASE WHEN from_address = '0x0000000000000000000000000000000000000000' THEN raw_amount / POW(10, 18) ELSE 0 END) AS mints_native
        , SUM(CASE WHEN to_address = '0x0000000000000000000000000000000000000000' THEN raw_amount / POW(10, 18) ELSE 0 END) AS burns_native
    FROM {{ source("ARBITRUM_FLIPSIDE", "ez_token_transfers") }}
    WHERE contract_address IN (SELECT LOWER(address) FROM {{ ref("dinari_tokens") }})
      AND (
          from_address = '0x0000000000000000000000000000000000000000'
          OR to_address = '0x0000000000000000000000000000000000000000'
      )
    GROUP BY 1, 2
)

, date_token_spine AS (
    SELECT ds.date, dt.address AS contract_address, dt.symbol
    FROM {{ ref("dim_date_spine") }} ds
    CROSS JOIN {{ ref("dinari_tokens") }} dt
    WHERE ds.date >= (SELECT MIN(date) FROM mint_burns)
      AND ds.date < TO_DATE(SYSDATE())
)

, daily_flows AS (
    SELECT
        dts.date
        , dts.contract_address
        , dts.symbol
        , COALESCE(mb.mints_native, 0) AS mints_native
        , COALESCE(mb.burns_native, 0) AS burns_native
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

, equity_prices AS (
    SELECT date, ticker, MAX(close) AS price
    FROM GOLD.EQUITIES.GOLD_EQUITIES_PRICE_HISTORICAL_DATA
    GROUP BY date, ticker
)

, with_price AS (
    SELECT
        cs.date
        , 'arbitrum' AS chain
        , cs.symbol
        , ep.price
        , cs.supply_native
    FROM cumulative_supply cs
    LEFT JOIN equity_prices ep
        ON cs.date = ep.date
        AND REPLACE(cs.symbol, '.D', '') = ep.ticker
    WHERE cs.supply_native > 0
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
