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
        , price * size AS volume
    FROM {{ ref('fact_hyperliquid_trades' )}}
)

, unique_traders AS (
    SELECT DISTINCT from_address
    FROM trades
)

, top_traders_1d AS (
    {{ get_user_volume_for_period('trades', 'date', 'from_address', 'volume', 1, 'trade_type') }}
)

, top_traders_7d AS (
    {{ get_user_volume_for_period('trades', 'date', 'from_address', 'volume', 7, 'trade_type') }}
)

, top_traders_30d AS (
    {{ get_user_volume_for_period('trades', 'date', 'from_address', 'volume', 30, 'trade_type') }}
)

, top_traders_90d AS (
    {{ get_user_volume_for_period('trades', 'date', 'from_address', 'volume', 90, 'trade_type') }}
)

SELECT 
    ut.from_address AS user 
    , COALESCE(t1dp.volume, 0) AS perp_trading_volume_1d
    , COALESCE(t1ds.volume, 0) AS spot_trading_volume_1d
    , COALESCE(t1dp.volume, 0) + COALESCE(t1ds.volume, 0) AS total_trading_volume_1d
    , COALESCE(t7dp.volume, 0) AS perp_trading_volume_7d
    , COALESCE(t7ds.volume, 0) AS spot_trading_volume_7d
    , COALESCE(t7dp.volume, 0) + COALESCE(t7ds.volume, 0) AS total_trading_volume_7d
    , COALESCE(t30dp.volume, 0) AS perp_trading_volume_30d
    , COALESCE(t30ds.volume, 0) AS spot_trading_volume_30d
    , COALESCE(t30dp.volume, 0) + COALESCE(t30ds.volume, 0) AS total_trading_volume_30d
    , COALESCE(t90dp.volume, 0) AS perp_trading_volume_90d
    , COALESCE(t90ds.volume, 0) AS spot_trading_volume_90d
    , COALESCE(t90dp.volume, 0) + COALESCE(t90ds.volume, 0) AS total_trading_volume_90d
FROM unique_traders ut
LEFT JOIN top_traders_1d t1dp ON ut.from_address = t1dp.from_address AND t1dp.trade_type = 'perp'
LEFT JOIN top_traders_1d t1ds ON ut.from_address = t1ds.from_address AND t1ds.trade_type = 'spot'
LEFT JOIN top_traders_7d t7dp ON ut.from_address = t7dp.from_address AND t7dp.trade_type = 'perp'
LEFT JOIN top_traders_7d t7ds ON ut.from_address = t7ds.from_address AND t7ds.trade_type = 'spot'
LEFT JOIN top_traders_30d t30dp ON ut.from_address = t30dp.from_address AND t30dp.trade_type = 'perp'
LEFT JOIN top_traders_30d t30ds ON ut.from_address = t30ds.from_address AND t30ds.trade_type = 'spot'
LEFT JOIN top_traders_90d t90dp ON ut.from_address = t90dp.from_address AND t90dp.trade_type = 'perp'
LEFT JOIN top_traders_90d t90ds ON ut.from_address = t90ds.from_address AND t90ds.trade_type = 'spot'