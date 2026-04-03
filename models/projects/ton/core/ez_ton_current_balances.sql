{{
    config(
        materialized="view",
        database="ton",
        schema="core",
        alias="ez_current_balances",
        snowflake_warehouse="TON_MD",
    )
}}

select *
from {{ ref("dim_ton_current_balances") }}