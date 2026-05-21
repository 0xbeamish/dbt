{{
    config(
        materialized="incremental",
        snowflake_warehouse="AAVE",
        unique_key=["tx_hash", "event_index"],
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{aave_liquidation_revenue('ethereum', 'aave_v3', '0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2', 'v3')}}