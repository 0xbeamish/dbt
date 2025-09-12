{{
    config(
        materialized="incremental",
        snowflake_warehouse="CELO",
        unique_key=["transaction_hash", "event_index", "trace_index"]
    )
}}

{{ transfers('celo', '42220') }}