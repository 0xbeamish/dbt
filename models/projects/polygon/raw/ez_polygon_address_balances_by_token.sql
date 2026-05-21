{{
    config(
        materialized="view",
        snowflake_warehouse="POLYGON",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select * from {{ ref("fact_polygon_address_balances_by_token") }}