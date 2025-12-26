{{ 
    config(
        materialized="table",
        snowflake_warehouse="SPARK"
    )
}}

{{ raw_aave_rpc_data("raw_spark_ethereum_borrows_deposits") }}
