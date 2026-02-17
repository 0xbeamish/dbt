{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v3_gnosis_deposits_borrows_lender_revenue",
        enabled=false,
    )
}}

{{ aave_deposits_borrows_lender_revenue('gnosis', 'AAVE V3', 'raw_aave_v3_gnosis_rpc_data', 'fact_aave_v3_gnosis_deposits_borrows_int')}}
