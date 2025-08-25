{{
    config(
        materialized='table',
        database='HYPERLIQUID',
        schema='CORE',
        alias='ez_metrics_by_user',
        tags=['ez_metrics']
    )
}}

WITH trades AS (
    SELECT 
        date 
        , from_address 
        , trade_type
        , quote_asset
        , price * size AS volume
    FROM {{ ref('fact_hyperliquid_trades' )}}
)

, unique_traders AS (
    SELECT DISTINCT from_address, trade_type, quote_asset
    FROM trades
)

, top_traders_1d AS (
    {{ get_user_volume_for_period('trades', 'date', 'from_address', 'volume', 1, ['trade_type', 'quote_asset']) }}
)

, top_traders_7d AS (
    {{ get_user_volume_for_period('trades', 'date', 'from_address', 'volume', 7, ['trade_type', 'quote_asset']) }}
)

, top_traders_30d AS (
    {{ get_user_volume_for_period('trades', 'date', 'from_address', 'volume', 30, ['trade_type', 'quote_asset']) }}
)

, top_traders_90d AS (
    {{ get_user_volume_for_period('trades', 'date', 'from_address', 'volume', 90, ['trade_type', 'quote_asset']) }}
)

SELECT 
    ut.from_address AS user 
    , ut.trade_type 
    , ut.quote_asset 
    , COALESCE(t1d.volume, 0) AS volume_1d
    , COALESCE(t7d.volume, 0) AS volume_7d
    , COALESCE(t30d.volume, 0) AS volume_30d
    , COALESCE(t90d.volume, 0) AS volume_90d
FROM unique_traders ut
LEFT JOIN top_traders_1d t1d ON ut.from_address = t1d.from_address AND ut.trade_type = t1d.trade_type AND ut.quote_asset = t1d.quote_asset
LEFT JOIN top_traders_7d t7d ON ut.from_address = t7d.from_address AND ut.trade_type = t7d.trade_type AND ut.quote_asset = t7d.quote_asset
LEFT JOIN top_traders_30d t30d ON ut.from_address = t30d.from_address AND ut.trade_type = t30d.trade_type AND ut.quote_asset = t30d.quote_asset
LEFT JOIN top_traders_90d t90d ON ut.from_address = t90d.from_address AND ut.trade_type = t90d.trade_type AND ut.quote_asset = t90d.quote_asset