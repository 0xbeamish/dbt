{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'BALANCER',
        database = 'RESULTS',
        schema = 'EZ_METRICS_RAW',
    )
}}

{{ get_balancer_v2_pool_metadata('arbitrum') }}