{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_deposits_borrows_lender_revenue('avalanche', 'AAVE V2', 'raw_aave_v2_avalanche_rpc_data', 'fact_aave_v2_avalanche_deposits_borrows_int')}}