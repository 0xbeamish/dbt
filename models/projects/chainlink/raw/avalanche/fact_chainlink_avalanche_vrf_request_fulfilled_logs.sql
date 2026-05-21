{{
    config(
        materialized="incremental",
        snowflake_warehouse="CHAINLINK",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}
{{ chainlink_vrf_request_fulfilled_logs('avalanche') }}