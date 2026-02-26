{{
    config(
        materialized = 'table',
        database = 'tether',
        schema = 'core',
        snowflake_warehouse = 'TETHER',
        tags=["ez_metrics", "ai_agent_enabled"],
        alias = 'ez_metrics_by_chain'
    )
}}

{{ ez_rwa_by_chain('tether') }}
