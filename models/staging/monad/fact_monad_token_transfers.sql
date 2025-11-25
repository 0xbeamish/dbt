{{ config(
    snowflake_warehouse="MONAD", 
    materialized="incremental", 
    unique_key=["transaction_hash", "event_index"],
) }}
{{ token_transfer_events('monad', realtime=False) }}
