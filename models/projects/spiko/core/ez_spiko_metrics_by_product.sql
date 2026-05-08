{{
    config(
        materialized = 'table',
        database = 'RESULTS',
        schema = 'EZ_METRICS_BY_DIMENSION',
        snowflake_warehouse = 'SPIKO',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{{ ez_rwa_by_product('spiko') }}
