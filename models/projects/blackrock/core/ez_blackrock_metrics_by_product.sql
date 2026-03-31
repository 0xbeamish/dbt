{{
    config(
        materialized = 'table',
        database = 'blackrock',
        schema = 'core',
        snowflake_warehouse = 'BLACKROCK',
        tags=["ez_metrics", "ai_agent_enabled"],
        group="ez_metrics",
        alias = 'ez_metrics_by_product'
    )
}}

{{ ez_rwa_by_product('blackrock') }}
