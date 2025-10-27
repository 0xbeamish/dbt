-- depends_on: {{ ref("fact_ton_address_credit_by_token") }}
-- depends_on: {{ ref("fact_ton_address_debit_by_token") }}
-- depends_on: {{ source("BALANCES", "dim_ton_current_balances") }}
{{
    config(
        materialized="table",
        snowflake_warehouse="TON_MD",
        incremental_predicates = ["DBT_INTERNAL_DEST.address_prefix = DBT_INTERNAL_SOURCE.address_prefix"]
    )
}}

{{ address_balances("ton") }}