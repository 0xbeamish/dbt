{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_v3_ecosystem_incentives('avalanche', '0x929EC64c34a17401F460460D4B9390518E5B473e', 'AAVE V3')}}