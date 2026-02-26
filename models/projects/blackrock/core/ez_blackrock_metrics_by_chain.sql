{{
    config(
        materialized = 'table',
        database = 'blackrock',
        schema = 'core',
        snowflake_warehouse = 'BLACKROCK',
        tags=["ez_metrics", "ai_agent_enabled"],
        alias = 'ez_metrics_by_chain'
    )
}}

{{ ez_rwa_by_chain('blackrock') }}
