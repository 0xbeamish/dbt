{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
    )
}}

-- HIP3 protocols: XYZ (TradeXYZ), VNTL (Ventuals), FLX (Felix), HYNA (Hyena), KM (Kinetiq Markets)
with base_trades as (
    select
        trade_timestamp::date as date,
        SPLIT_PART(base_asset, ':', 2) AS base_asset_clean,
        CASE
            WHEN base_asset ILIKE '%xyz%' THEN 'XYZ'
            WHEN base_asset ILIKE '%vntl%' THEN 'VNTL'
            WHEN base_asset ILIKE '%flx%' THEN 'FLX'
            WHEN base_asset ILIKE '%hyna%' THEN 'HYNA'
            WHEN base_asset ILIKE '%km%' THEN 'KM'
            WHEN base_asset ILIKE '%cash%' THEN 'CASH'
        END AS provider,
        transaction_hash,
        from_address,
        fee,
        price,
        size
    from {{ ref("fact_hyperliquid_perp_trades") }}
    where
        base_asset ilike '%xyz%' OR
        base_asset ilike '%flx%' OR
        base_asset ilike '%vntl%' OR
        base_asset ilike '%hyna%' OR
        base_asset ilike '%km%' OR
        base_asset ilike '%cash%'
),

-- DAU aggregated at date + provider level (users should only be counted once per provider per day)
dau_by_provider as (
    select
        date,
        provider,
        COUNT(DISTINCT from_address) as perp_dau
    from base_trades
    group by 1, 2
),

-- Other metrics aggregated at date + base_asset + provider level
metrics_by_asset as (
    select
        date,
        base_asset_clean,
        provider,
        COUNT(DISTINCT transaction_hash) as perp_txns,
        SUM(fee) as fees,
        SUM(price * size / 2) as volume -- dividing by 2 because our trades data includes records for both sides (buy and sell)
    from base_trades
    group by 1, 2, 3
)

, open_interest as (
    SELECT 
        date
        , UPPER(SPLIT_PART(symbol, ':', 1)) AS provider
        , SPLIT_PART(symbol, ':', 2) AS symbol
        , MAX(open_interest) as open_interest
        , MAX(funding_rate) as funding_rate
    FROM {{ ref('fact_hyperliquid_oi_and_funding_custom_dexs') }}
    group by 1, 2, 3
)

select
    m.date,
    m.base_asset_clean,
    m.provider,
    m.perp_txns,
    d.perp_dau,
    m.fees,
    m.volume,
    oi.open_interest,
    oi.funding_rate
from metrics_by_asset m
left join dau_by_provider d
    on m.date = d.date
    and m.provider = d.provider
left join open_interest oi
    on m.date = oi.date
    and m.provider = oi.provider
    and m.base_asset_clean = oi.symbol