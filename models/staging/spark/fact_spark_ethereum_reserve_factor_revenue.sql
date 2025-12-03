{{ 
    config(
    materialized = 'table',
    snowflake_warehouse = 'SPARK'
    )
}}

{{ aave_v3_reserve_factor_revenue('ethereum', '0xc13e21b648a5ee794902342038ff3adab66be987', 'Spark') }}