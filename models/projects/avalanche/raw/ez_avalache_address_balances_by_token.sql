{{
    config(
        materialized="view",
        snowflake_warehouse="AVALANCHE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select * from {{ ref("fact_avalanche_address_balances_by_token") }}