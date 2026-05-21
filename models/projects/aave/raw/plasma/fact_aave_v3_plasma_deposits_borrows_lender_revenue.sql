{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_deposits_borrows_lender_revenue('plasma', 'AAVE V3', 'raw_aave_v3_plasma_rpc_data', 'fact_aave_v3_plasma_deposits_borrows_int')}}
