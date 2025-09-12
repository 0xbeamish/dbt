{{
    config(
        materialized="incremental",
        snowflake_warehouse="KAIA_LG",
        unique_key=["transaction_hash", "event_index", "trace_index"]
    )
}}

{{ transfers('kaia', '8217') }}
