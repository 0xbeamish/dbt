{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'BALANCER',
        database = 'RESULTS',
        schema = 'EZ_METRICS_RAW',
        enabled=false,
    )
}}

{{ get_balancer_v2_swap_fee_changes('gnosis') }}
