{{
    config(
        materialized="table",
        snowflake_warehouse="HYPURRFI",
    )
}}

{{ aave_deposits_borrows_lender_revenue('hyperevm', 'HYPURRFI', 'raw_hypurrfi_hyperevm_rpc_data', 'fact_hypurrfi_hyperevm_deposits_borrows_int')}}
