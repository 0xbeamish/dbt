{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'SYRUP',
        database = 'SYRUP',
        schema = 'core',
        tags=["ez_metrics", "ai_agent_enabled"],
        alias = 'ez_metrics_by_pool_type'
    )
}}
SELECT 
    *
FROM {{ ref('ez_maple_metrics_by_pool_type') }}
