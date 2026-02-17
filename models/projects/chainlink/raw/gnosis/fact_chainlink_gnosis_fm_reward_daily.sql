{{
    config(
        materialized="table",
        snowflake_warehouse="CHAINLINK",
        database="chainlink",
        schema="raw",
        alias="fact_gnosis_fm_reward_daily",
        enabled=false,
    )
}}

{{ chainlink_fm_rewards_daily('gnosis')}}
