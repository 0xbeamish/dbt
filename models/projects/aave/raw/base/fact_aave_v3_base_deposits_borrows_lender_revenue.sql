{{
    config(
        materialized="table",
        database="aave",
        schema="raw",
        alias="fact_v3_base_deposits_borrows_lender_revenue",
        snowflake_warehouse="AAVE",
    )
}}

{{ aave_deposits_borrows_lender_revenue('base', 'AAVE V3', 'raw_aave_v3_base_rpc_data', 'fact_aave_v3_base_deposits_borrows_int')}}