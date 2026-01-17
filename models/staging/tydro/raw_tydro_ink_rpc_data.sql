{{
    config(
        materialized="table",
        snowflake_warehouse="TYDRO"
    )
}}

{{ raw_aave_rpc_data('raw_tydro_ink_borrows_deposits') }}
