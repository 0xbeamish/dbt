{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        enabled=false,
    )
}}

{{ aave_deposits_borrows_lender_revenue('gnosis', 'AAVE V3', 'raw_aave_v3_gnosis_rpc_data', 'fact_aave_v3_gnosis_deposits_borrows_int')}}
