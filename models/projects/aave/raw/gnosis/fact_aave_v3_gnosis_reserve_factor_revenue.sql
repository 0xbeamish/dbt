{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        enabled=false,
    )
}}

{{ aave_v3_reserve_factor_revenue('gnosis', '0xb50201558B00496A145fE76f7424749556E326D8', 'AAVE V3')}}
