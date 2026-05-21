{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_v2_ecosystem_incentives('avalanche', '0x01D83Fe6A10D2f2B7AF17034343746188272cAc9', 'AAVE V2')}}