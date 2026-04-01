{{
    config(
        materialized = 'table',
        database = 'superstate',
        schema = 'core',
        snowflake_warehouse = 'SUPERSTATE',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias = 'ez_metrics_by_product'
    )
}}

{{ ez_rwa_by_product('superstate') }}

