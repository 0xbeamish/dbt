{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date_start", "admin_address"],
        snowflake_warehouse="CHAINLINK",
        database="chainlink",
        schema="raw",
        alias="fact_gnosis_fm_reward_daily",
        enabled=false,
    )
}}

{{ chainlink_fm_rewards_daily('gnosis')}}
