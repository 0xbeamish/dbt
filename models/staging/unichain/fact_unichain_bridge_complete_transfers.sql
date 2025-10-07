{{
    config(
        materialized="table",
        snowflake_warehouse="UNICHAIN",
    )
}}

{{ combine_l1_l2_transfers('unichain') }} 
