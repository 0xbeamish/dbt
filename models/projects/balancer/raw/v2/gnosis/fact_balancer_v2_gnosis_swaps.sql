{{
    config(
        materialized = 'incremental',
        snowflake_warehouse = 'MEDIUM',
        database = 'BALANCER',
        schema = 'raw',
        alias = 'fact_balancer_v2_gnosis_swaps',
        enabled=false,
    )
}}

{{ get_balancer_v2_swaps('gnosis') }}
