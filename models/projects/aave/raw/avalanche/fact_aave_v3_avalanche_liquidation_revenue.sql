{{
    config(
        materialized="incremental",
        snowflake_warehouse="AAVE",
        unique_key=["tx_hash", "event_index"],
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{aave_liquidation_revenue('avalanche', 'aave_v3', '0x794a61358D6845594F94dc1DB02A252b5b4814aD', 'v3')}}