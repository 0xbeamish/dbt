{{
    config(
        materialized='table',
        database='HYPERLIQUID',
        schema='CORE',
        alias='ez_metrics_by_user',
        group="ez_metrics",
        tags=['ez_metrics', 'ai_agent_enabled', 'production'],
        snowflake_warehouse='HYPERLIQUID'
    )
}}


SELECT 
    user 
    , trade_type 
    , quote_asset 
    , volume_1d
    , volume_7d
    , volume_30d
    , volume_90d
FROM {{ ref("fact_hyperliquid_metrics_by_user") }}