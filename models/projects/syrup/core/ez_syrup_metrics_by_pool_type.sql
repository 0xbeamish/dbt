{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'SYRUP',
        database = 'RESULTS',
        schema = 'EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}
SELECT 
    *
FROM {{ ref('ez_maple_metrics_by_pool_type') }}
