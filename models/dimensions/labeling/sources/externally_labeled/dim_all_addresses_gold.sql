{{
    config(
        materialized="view",
        snowflake_warehouse='LABELING'
    )
}}

SELECT * FROM {{ ref("dim_all_addresses_silver" )}}
