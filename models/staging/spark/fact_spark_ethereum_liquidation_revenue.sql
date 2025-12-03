{{ 
    config(
        materialized = 'table',
        snowflake_warehouse = 'SPARK'
    )
}}

{{ aave_liquidation_revenue('ethereum', 'Spark', '0xc13e21b648a5ee794902342038ff3adab66be987') }}