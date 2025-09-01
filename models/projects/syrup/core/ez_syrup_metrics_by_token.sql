{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'SYRUP',
        database = 'SYRUP',
        schema = 'core',
        tags=["ez_metrics"],
        alias = 'ez_metrics_by_token'
    )
}}
SELECT 
    *
FROM {{ ref('ez_maple_metrics_by_token') }}
