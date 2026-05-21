{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_v3_ecosystem_incentives('bsc', '0xC206C2764A9dBF27d599613b8F9A63ACd1160ab4', 'AAVE V3')}}