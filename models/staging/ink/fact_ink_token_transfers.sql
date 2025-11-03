{{ 
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "event_index"],
        snowflake_warehouse="INK"
    )
}}
{{ token_transfer_events("ink") }}