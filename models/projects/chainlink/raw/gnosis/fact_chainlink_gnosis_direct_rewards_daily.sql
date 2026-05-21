{{
    config(
        materialized="table",
        snowflake_warehouse="CHAINLINK",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        enabled=false
    )
}}

{{ chainlink_direct_operator_rewards_daily('gnosis')}}
