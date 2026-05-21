{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_v3_reserve_factor_revenue('avalanche', '0x794a61358D6845594F94dc1DB02A252b5b4814aD', 'AAVE V3')}}