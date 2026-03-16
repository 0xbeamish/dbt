{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="raw_horizon_ethereum_rpc_data",
    )
}}

{{ raw_aave_rpc_data('raw_aave_horizon_ethereum_borrows_deposits_revenue') }}
