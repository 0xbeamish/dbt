{{
    config(
        materialized = 'incremental',
        snowflake_warehouse = 'MEDIUM',
        database = 'RESULTS',
        schema = 'EZ_METRICS_RAW',
    )
}}

{{ get_balancer_v2_swaps('ethereum') }}