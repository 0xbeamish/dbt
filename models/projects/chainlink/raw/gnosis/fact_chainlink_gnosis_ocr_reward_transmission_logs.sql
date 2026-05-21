{{
    config(
        materialized="incremental",
        snowflake_warehouse="CHAINLINK",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        enabled=false,
    )
}}

{{ chainlink_logs('gnosis', ('0xd0d9486a2c673e2a4b57fc82e4c8a556b3e2b82dd5db07e2c04a920ca0f469b6'))}}
