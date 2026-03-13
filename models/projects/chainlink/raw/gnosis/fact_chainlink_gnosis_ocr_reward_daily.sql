{{
    config(
        materialized="incremental",
        unique_key=["date_start", "admin_address"],
        snowflake_warehouse="CHAINLINK",
        database="chainlink",
        schema="raw",
        alias="fact_gnosis_ocr_reward_daily",
        enabled=false,
    )
}}

 {{ chainlink_ocr_rewards_daily('gnosis') }}
