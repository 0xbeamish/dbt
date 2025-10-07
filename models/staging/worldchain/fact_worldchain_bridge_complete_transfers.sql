{{
    config(
        materialized="table",
        snowflake_warehouse="WORLDCHAIN",
    )
}}

{{ combine_l1_l2_transfers('worldchain') }} 
