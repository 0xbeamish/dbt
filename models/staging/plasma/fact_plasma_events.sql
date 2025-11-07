{{ config(
    materialized="incremental", 
    snowflake_warehouse="PLASMA", 
    unique_key=["transaction_hash", "event_index"],
    tags=["realtime"]
) }}

{{ clean_goldsky_events_v2('plasma', realtime=True) }}