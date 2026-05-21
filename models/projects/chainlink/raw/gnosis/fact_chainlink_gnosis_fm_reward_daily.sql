{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date_start", "admin_address"],
        snowflake_warehouse="CHAINLINK",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        enabled=false,
    )
}}

{{ chainlink_fm_rewards_daily('gnosis')}}
