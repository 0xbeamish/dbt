{{
    config(
        materialized="view",
        snowflake_warehouse="MANTLE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select * from {{ ref("fact_mantle_address_balances_by_token") }}