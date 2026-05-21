{{
    config(
        materialized="table",
        snowflake_warehouse="CHAINLINK",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}


{{chainlink_automation_rewards_daily ('avalanche')}} 