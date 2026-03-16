{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_horizon_ethereum_deposits_borrows_lender_revenue",
    )
}}

{{ aave_deposits_borrows_lender_revenue('ethereum', 'AAVE Horizon', 'raw_aave_horizon_ethereum_rpc_data', 'fact_aave_horizon_ethereum_deposits_borrows_int')}}
