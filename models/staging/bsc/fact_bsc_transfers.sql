{{
    config(
        materialized="incremental",
        snowflake_warehouse="BSC",
        unique_key=["transaction_hash", "event_index", "trace_index"]
    )
}}

{{ transfers('bsc', '56') }}

