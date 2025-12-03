{{ 
    config(
        materialized = 'table',
        snowflake_warehouse = 'SPARK'
    )
}}

{{ aave_liquidation_revenue('gnosis', 'Spark', '0x2dae5307c5e3fd1cf5a72cb6f698f915860607e0') }}