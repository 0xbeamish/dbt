{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
    )
}}

-- HIP3 protocols: XYZ (TradeXYZ), VNTL (Ventuals), FLX (Felix), HYNA (Hyena), KM (Kinetiq Markets), CASH (DreamCash), PARA
WITH base_trades AS (
    SELECT
        trade_timestamp::date AS date
        , transaction_hash
        , from_address
        , fee
        , price
        , size
        , SPLIT_PART(base_asset, ':', 2) AS base_asset_clean
        , CASE
            WHEN base_asset ILIKE '%xyz%' THEN 'XYZ'
            WHEN base_asset ILIKE '%vntl%' THEN 'VNTL'
            WHEN base_asset ILIKE '%flx%' THEN 'FLX'
            WHEN base_asset ILIKE '%hyna%' THEN 'HYNA'
            WHEN base_asset ILIKE '%km%' THEN 'KM'
            WHEN base_asset ILIKE '%cash%' THEN 'CASH'
            WHEN base_asset ILIKE '%para%' THEN 'PARA'
        END AS provider
    FROM {{ ref("fact_hyperliquid_perp_trades") }}
    WHERE
        base_asset ILIKE '%xyz%'
        OR base_asset ILIKE '%flx%'
        OR base_asset ILIKE '%vntl%'
        OR base_asset ILIKE '%hyna%'
        OR base_asset ILIKE '%km%'
        OR base_asset ILIKE '%cash%'
        OR base_asset ILIKE '%para%'
)

-- DAU aggregated at date + provider level (users should only be counted once per provider per day)
, dau_by_provider AS (
    SELECT
        date
        , provider
        , COUNT(DISTINCT from_address) AS perp_dau
    FROM base_trades
    GROUP BY 1, 2
)

-- Other metrics aggregated at date + base_asset + provider level
, metrics_by_asset AS (
    SELECT
        date
        , base_asset_clean
        , provider
        , COUNT(DISTINCT transaction_hash) AS perp_txns
        , SUM(fee) AS fees
        , SUM(price * size / 2) AS volume -- dividing by 2 because our trades data includes records for both sides (buy and sell)
    FROM base_trades
    GROUP BY 1, 2, 3
)

, open_interest AS (
    SELECT
        date
        , UPPER(SPLIT_PART(symbol, ':', 1)) AS provider
        , SPLIT_PART(symbol, ':', 2) AS symbol
        , MAX(open_interest) AS open_interest
        , MAX(funding_rate) AS funding_rate
    FROM {{ ref('fact_hyperliquid_oi_and_funding_custom_dexs') }}
    GROUP BY 1, 2, 3
)

SELECT
    m.date
    , m.base_asset_clean
    , m.provider
    , m.perp_txns
    , d.perp_dau
    , m.fees
    , m.volume
    , oi.open_interest
    , oi.funding_rate
FROM metrics_by_asset AS m
LEFT JOIN dau_by_provider AS d
    ON
        m.date = d.date
        AND m.provider = d.provider
LEFT JOIN open_interest AS oi
    ON
        m.date = oi.date
        AND m.provider = oi.provider
        AND m.base_asset_clean = oi.symbol
