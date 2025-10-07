{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPEREVM",
        unique_key=["transaction_hash", "event_index", "trace_index"]
    )
}}

{{ transfers('hyperevm', '999') }}