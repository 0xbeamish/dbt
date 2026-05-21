{{
    config(
        materialized="view",
        snowflake_warehouse="SUI",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select * from {{ ref("fact_sui_address_balances_by_token") }}