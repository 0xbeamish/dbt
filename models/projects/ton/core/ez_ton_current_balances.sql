{{
    config(
        materialized="view",
        database="RESULTS",
        schema="EZ_METRICS",
        snowflake_warehouse="TON_MD",
    )
}}

select *
from {{ ref("dim_ton_current_balances") }}