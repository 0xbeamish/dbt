{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_deposits_borrows_lender_revenue('polygon', 'AAVE V3', 'raw_aave_v3_polygon_rpc_data', 'fact_aave_v3_polygon_deposits_borrows_int')}}