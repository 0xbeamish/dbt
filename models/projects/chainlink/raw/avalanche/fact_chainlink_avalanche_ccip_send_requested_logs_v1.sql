{{
    config(
        materialized="incremental",
        snowflake_warehouse="CHAINLINK",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ chainlink_logs('avalanche', ('0xaffc45517195d6499808c643bd4a7b0ffeedf95bea5852840d7bfcf63f59e821'))}}