{{
    config(
        materialized="table",
        snowflake_warehouse="OPTIMISM",
    )
}}

{{ combine_l1_l2_transfers('optimism') }} 
