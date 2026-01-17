{{
    config(
        materialized="table",
        snowflake_warehouse="TYDRO",
    )
}}

{{ aave_deposits_borrows_lender_revenue('ink', 'TYDRO', 'raw_tydro_ink_rpc_data', 'fact_tydro_ink_deposits_borrows_int')}}
