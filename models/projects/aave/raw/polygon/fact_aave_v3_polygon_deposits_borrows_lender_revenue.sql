{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v3_polygon_deposits_borrows_lender_revenue",
    )
}}

{{ aave_deposits_borrows_lender_revenue('polygon', 'AAVE V3', 'raw_aave_v3_polygon_rpc_data', 'fact_aave_v3_polygon_deposits_borrows_int')}}