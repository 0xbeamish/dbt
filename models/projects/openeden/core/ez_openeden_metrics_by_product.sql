{{
    config(
        materialized = 'table',
        database = 'openeden',
        schema = 'core',
        snowflake_warehouse = 'OPENEDEN',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias = 'ez_metrics_by_product'
    )
}}

{{ ez_rwa_by_product('openeden') }}