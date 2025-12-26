{{
    config(
        materialized="table",
        snowflake_warehouse="SPARK",
    )
}}

{{ aave_deposits_borrows_lender_revenue('ethereum', 'spark', 'raw_spark_ethereum_rpc_data', 'fact_spark_ethereum_deposits_borrows_int')}}