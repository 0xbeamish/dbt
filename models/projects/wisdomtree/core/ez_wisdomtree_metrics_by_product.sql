{{
    config(
        materialized = 'table',
        database = 'wisdomtree',
        schema = 'core',
        snowflake_warehouse = 'WISDOMTREE',
        tags=["ez_metrics"],
        alias = 'ez_metrics_by_product'
    )
}}

{{ ez_rwa_by_product('wisdomtree') }}
