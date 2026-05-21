{{
    config(
        materialized="view",
        snowflake_warehouse="ETHEREUM",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select * from {{ ref("fact_ethereum_address_balances_by_token") }}