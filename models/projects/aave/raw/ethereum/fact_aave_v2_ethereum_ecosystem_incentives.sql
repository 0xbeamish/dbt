{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_v2_ecosystem_incentives('ethereum', '0xd784927Ff2f95ba542BfC824c8a8a98F3495f6b5', 'AAVE V2')}}