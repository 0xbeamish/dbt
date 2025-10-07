{{
    config(
        materialized="table",
        snowflake_warehouse="BRIDGE_MD",
    )
}}

{{ combine_l1_l2_transfers('soneium') }} 
