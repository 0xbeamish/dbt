{{
    config(
        materialized="incremental",
        unique_key=["date_start", "admin_address"],
        snowflake_warehouse="CHAINLINK",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        enabled=false,
    )
}}

 {{ chainlink_ocr_rewards_daily('gnosis') }}
