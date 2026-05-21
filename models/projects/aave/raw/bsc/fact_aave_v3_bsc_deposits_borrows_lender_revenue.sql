{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_deposits_borrows_lender_revenue('bsc', 'AAVE V3', 'raw_aave_v3_bsc_rpc_data', 'fact_aave_v3_bsc_deposits_borrows_int')}}