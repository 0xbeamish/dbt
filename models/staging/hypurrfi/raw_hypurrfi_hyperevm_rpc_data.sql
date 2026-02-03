{{
    config(
        materialized="table",
        snowflake_warehouse="HYPURRFI"
    )
}}

{{ raw_aave_rpc_data('raw_hypurrfi_hyperevm_borrows_deposits_revenue') }}
