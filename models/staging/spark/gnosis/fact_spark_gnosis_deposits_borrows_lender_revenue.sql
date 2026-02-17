{{
    config(
        materialized="table",
        snowflake_warehouse="SPARK",
        enabled=false,
    )
}}

{{ aave_deposits_borrows_lender_revenue('gnosis', 'spark', 'raw_spark_gnosis_rpc_data', 'fact_spark_gnosis_deposits_borrows_int')}}
