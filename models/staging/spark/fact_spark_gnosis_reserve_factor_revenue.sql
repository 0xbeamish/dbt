{{ 
    config(
    materialized = 'table',
    snowflake_warehouse = 'SPARK'
    )
}}

{{ aave_v3_reserve_factor_revenue('gnosis', '0x2dae5307c5e3fd1cf5a72cb6f698f915860607e0', 'Spark') }}