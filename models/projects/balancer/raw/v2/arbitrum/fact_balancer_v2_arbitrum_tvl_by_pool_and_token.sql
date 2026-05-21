{{
    config(
        materialized='table',
        snowflake_warehouse='BALANCER',
        database='RESULTS',
        schema='EZ_METRICS_RAW',
    )
}}

{{ get_balancer_v2_tvl_by_pool_and_token('arbitrum') }}