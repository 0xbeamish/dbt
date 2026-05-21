{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{aave_liquidation_revenue('plasma', 'aave_v3', '0x925a2A7214Ed92428B5b1B090F80b25700095e12', 'v3')}}