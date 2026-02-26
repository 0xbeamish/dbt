{{
    config(
        materialized = 'table',
        database = 'superstate',
        schema = 'core',
        snowflake_warehouse = 'SUPERSTATE',
        tags=["ez_metrics", "ai_agent_enabled"],
        alias = 'ez_metrics_by_chain'
    )
}}

{{ ez_rwa_by_chain('superstate') }}
