{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        enabled=false,
    )
}}

{{ aave_v3_ecosystem_incentives('gnosis', '0xaD4F91D26254B6B0C6346b390dDA2991FDE2F20d', 'AAVE V3')}}
