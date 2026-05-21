{{
    config(
        materialized="incremental",
        snowflake_warehouse="AAVE",
        unique_key=["tx_hash", "event_index"],
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        enabled=false,
    )
}}

{{aave_liquidation_revenue('gnosis', 'aave_v3', '0xb50201558B00496A145fE76f7424749556E326D8', 'v3')}}
