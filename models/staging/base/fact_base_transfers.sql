{{
    config(
        materialized="incremental",
        snowflake_warehouse="BASE_MD",
        unique_key=["transaction_hash", "event_index", "trace_index"]
    )
}}

{{ transfers('base', '8453') }}

