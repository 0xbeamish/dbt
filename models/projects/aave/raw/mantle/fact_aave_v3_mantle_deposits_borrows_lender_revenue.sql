{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v3_mantle_deposits_borrows_lender_revenue",
    )
}}

{{ aave_deposits_borrows_lender_revenue('mantle', 'AAVE V3', 'raw_aave_v3_mantle_rpc_data', 'fact_aave_v3_mantle_deposits_borrows_int')}}