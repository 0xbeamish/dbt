{{
    config(
        materialized = 'table',
        database = 'wisdomtree',
        schema = 'core',
        snowflake_warehouse = 'WISDOMTREE',
        tags=["ez_metrics"],
        alias = 'ez_metrics_by_chain'
    )
}}

{{ ez_rwa_by_chain('wisdomtree') }}
