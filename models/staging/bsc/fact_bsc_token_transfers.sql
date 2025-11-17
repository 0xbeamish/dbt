{{ 
    config(
        snowflake_warehouse="BSC",
        materialized="incremental",
        unique_key=["transaction_hash", "event_index"]
    ) 
}}

{{ token_transfer_events('bsc') }}

