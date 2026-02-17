{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'BALANCER',
        database = 'BALANCER',
        schema = 'raw',
        alias = 'fact_balancer_v2_gnosis_swap_fee_changes',
        enabled=false,
    )
}}

{{ get_balancer_v2_swap_fee_changes('gnosis') }}
