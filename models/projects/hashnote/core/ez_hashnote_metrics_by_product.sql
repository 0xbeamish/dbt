{{
    config(
        materialized = 'table',
        database = 'hashnote',
        schema = 'core',
        snowflake_warehouse = 'HASHNOTE',
        tags=["ez_metrics", "ai_agent_enabled"],
        alias = 'ez_metrics_by_product'
    )
}}

{{ ez_rwa_by_product('hashnote') }}
