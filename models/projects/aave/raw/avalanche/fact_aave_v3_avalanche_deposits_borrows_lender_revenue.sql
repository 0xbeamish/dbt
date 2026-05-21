{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_deposits_borrows_lender_revenue('avalanche', 'AAVE V3', 'raw_aave_v3_avalanche_rpc_data', 'fact_aave_v3_avalanche_deposits_borrows_int')}}