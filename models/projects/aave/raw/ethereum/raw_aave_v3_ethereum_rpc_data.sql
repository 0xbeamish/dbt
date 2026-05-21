{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ raw_aave_rpc_data('raw_aave_v3_ethereum_borrows_deposits_revenue', 'raw_aave_v3_lending_ethereum') }}