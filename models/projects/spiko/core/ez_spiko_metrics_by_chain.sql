{{
    config(
        materialized = 'table',
        database = 'spiko',
        schema = 'core',
        snowflake_warehouse = 'SPIKO',
        tags=["ez_metrics", "ai_agent_enabled"],
        alias = 'ez_metrics_by_chain'
    )
}}

{{ ez_rwa_by_chain('spiko') }}
