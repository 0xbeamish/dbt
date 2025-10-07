{{
    config(
        materialized="table",
        snowflake_warehouse="INK",
    )
}}


{{ combine_l1_l2_transfers('ink') }} 
