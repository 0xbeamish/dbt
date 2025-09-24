{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v3_bsc_deposits_borrows_lender_revenue",
    )
}}

{{ aave_deposits_borrows_lender_revenue('bsc', 'AAVE V3', 'raw_aave_v3_bsc_rpc_data', 'fact_aave_v3_bsc_deposits_borrows_int')}}