{{ config(
    snowflake_warehouse="MONAD", 
    materialized="incremental", 
    unique_key=["transaction_hash", "event_index"],
    tags=["realtime"]
) }}
{{ token_transfer_events('monad', realtime=True) }}
