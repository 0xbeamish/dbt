{{
    config(
        materialized="incremental",
        snowflake_warehouse="PLASMA",
        unique_key=["transaction_hash", "event_index", "trace_index"]
    )
}}

{{ transfers('plasma', '9745') }}