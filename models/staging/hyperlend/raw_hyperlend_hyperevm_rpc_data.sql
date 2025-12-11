{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLEND"
    )
}}

{{ raw_aave_rpc_data('raw_hyperlend_hyperevm_borrows_deposits_revenue') }}