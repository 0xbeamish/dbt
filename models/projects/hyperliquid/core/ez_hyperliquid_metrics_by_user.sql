{{
    config(
        materialized='table',
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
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