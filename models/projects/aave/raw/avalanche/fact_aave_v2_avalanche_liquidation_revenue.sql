{{
    config(
        materialized="incremental",
        snowflake_warehouse="AAVE",
        unique_key=["tx_hash", "event_index"],
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{aave_liquidation_revenue('avalanche', 'aave_v2', '0x4F01AeD16D97E3aB5ab2B501154DC9bb0F1A5A2C', 'v2')}}