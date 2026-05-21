{{
    config(
        materialized="table",
        snowflake_warehouse="CHAINLINK",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ chainlink_direct_operator_rewards_daily('avalanche')}}