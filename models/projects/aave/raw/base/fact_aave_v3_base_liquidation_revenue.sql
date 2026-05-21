{{
    config(
        materialized="incremental",
        snowflake_warehouse="AAVE",
        unique_key=["tx_hash", "event_index"],
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{aave_liquidation_revenue('base', 'aave_v3', '0xA238Dd80C259a72e81d7e4664a9801593F98d1c5', 'v3')}}