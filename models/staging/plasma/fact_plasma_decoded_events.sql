{{ config(
    materialized="incremental", 
    snowflake_warehouse="PLASMA", 
    unique_key=["transaction_hash", "event_index"], 
    tags=["realtime"],
    group="realtime",
)
}}

{{ decode_artemis_events("plasma", realtime=True) }}
