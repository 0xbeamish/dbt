{{ config(
    materialized="incremental", 
    snowflake_warehouse="TEMPO_ANDANTINO", 
    unique_key=["transaction_hash", "event_index"]
)
}}

{{ decode_artemis_events("tempo_andantino") }}
