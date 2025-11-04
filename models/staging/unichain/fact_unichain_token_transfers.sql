{{ 
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "event_index"],
        snowflake_warehouse="UNICHAIN"
    )
}}
{{ token_transfer_events("unichain") }}