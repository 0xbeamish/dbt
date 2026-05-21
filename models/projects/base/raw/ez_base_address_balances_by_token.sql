{{
    config(
        materialized="view",
        snowflake_warehouse="BASE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select * from {{ ref("fact_base_address_balances_by_token") }}