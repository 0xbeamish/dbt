{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ raw_aave_rpc_data('raw_aave_v2_avalanche_borrows_deposits_revenue') }}