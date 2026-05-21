{{
    config(
        materialized="incremental",
        snowflake_warehouse="AAVE",
        unique_key=["tx_hash", "event_index"],
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{aave_liquidation_revenue('polygon', 'aave_v2', '0x8dff5e27ea6b7ac08ebfdf9eb090f32ee9a30fcf', 'v2')}}