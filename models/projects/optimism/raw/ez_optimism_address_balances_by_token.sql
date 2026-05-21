{{
    config(
        materialized="view",
        snowflake_warehouse="OPTIMISM",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select * from {{ ref("fact_optimism_address_balances_by_token") }}