{{ config(
    snowflake_warehouse="PLASMA", 
    materialized="incremental", 
    unique_key=["transaction_hash", "event_index"],
    tags=["realtime"]
) }}
{{ token_transfer_events('plasma', realtime=True) }}
