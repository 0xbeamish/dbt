{{
    config(
        snowflake_warehouse="COMMON",
        database="RESULTS",
        schema="EZ_METRICS",
        materialized='view'
    )
}}


select
    *
from {{ref("dim_contracts_gold")}}