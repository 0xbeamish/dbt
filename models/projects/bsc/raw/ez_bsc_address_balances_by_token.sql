{{
    config(
        materialized="view",
        snowflake_warehouse="BSC",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select * from {{ ref("fact_bsc_address_balances_by_token") }}