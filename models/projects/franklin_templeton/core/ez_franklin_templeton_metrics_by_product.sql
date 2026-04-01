{{
    config(
        materialized = 'table',
        database = 'franklin_templeton',
        schema = 'core',
        snowflake_warehouse = 'FRANKLIN_TEMPLETON',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias = 'ez_metrics_by_product'
    )
}}

{{ ez_rwa_by_product('franklin_templeton') }}
