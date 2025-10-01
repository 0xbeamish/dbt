{{
    config(
        materialized="view",
    )
}}

SELECT * FROM {{ ref("dim_all_addresses_silver" )}}
