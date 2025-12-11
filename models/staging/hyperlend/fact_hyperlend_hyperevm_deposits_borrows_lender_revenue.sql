{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLEND",
    )
}}

{{ aave_deposits_borrows_lender_revenue('hyperevm', 'HYPERLEND', 'raw_hyperlend_hyperevm_rpc_data', 'fact_hyperlend_hyperevm_deposits_borrows_int')}}